import Foundation
import Network
import SystemConfiguration

public struct VPNRouteSnapshot: Equatable, Sendable {
    public let vpnInterfaces: [VPNInterfaceInfo]
    public let defaultRouteInterface: String?
    public let splitTunnelInterfaces: Set<String>

    public init(
        vpnInterfaces: [VPNInterfaceInfo],
        defaultRouteInterface: String?,
        splitTunnelInterfaces: Set<String> = []
    ) {
        self.vpnInterfaces = vpnInterfaces
        self.defaultRouteInterface = defaultRouteInterface
        self.splitTunnelInterfaces = splitTunnelInterfaces
    }

    /// Returns the VPN interface that is BOTH up with an IP address AND actively carrying
    /// outbound internet traffic (either as the global default route or via `0/1` + `128.0/1` split-default routes).
    public var activeRoutedVPNInterface: String? {
        let upNames = Set(vpnInterfaces.map(\.name))

        if let def = defaultRouteInterface,
           VPNRouteAnalyzer.isVPNInterfaceName(def),
           upNames.contains(def) {
            return def
        }

        if let split = splitTunnelInterfaces.sorted().first(where: { upNames.contains($0) && VPNRouteAnalyzer.isVPNInterfaceName($0) }) {
            return split
        }

        return nil
    }

    /// True only when an active VPN tunnel interface is actually routing default outbound traffic.
    public var hasActiveRoutedVPN: Bool {
        activeRoutedVPNInterface != nil
    }
}

public enum AutoKillSwitchDecision: Equatable, Sendable {
    case noAction
    case trigger(reason: String)
}

public enum VPNRouteAnalyzer {
    public static func isVPNInterfaceName(_ name: String) -> Bool {
        name.hasPrefix("utun")
            || name.hasPrefix("ipsec")
            || name.hasPrefix("ppp")
            || name.hasPrefix("wg")
            || name.hasPrefix("tun")
            || name.hasPrefix("tap")
    }

    /// Reads the current global IPv4 primary interface directly from macOS SystemConfiguration (< 1ms, no subprocess).
    public static func readPrimaryIPv4Interface() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "com.ipkillswitch.route" as CFString, nil, nil),
              let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let primary = dict["PrimaryInterface"] as? String,
              !primary.isEmpty else {
            return nil
        }
        return primary
    }

    /// Parses macOS `netstat -rn -f inet` output to determine the active global IPv4 default
    /// route interface and any VPN interfaces holding `0/1` + `128.0/1` split-default routes.
    public static func parseIPv4RoutingTable(_ output: String) -> (defaultInterface: String?, splitTunnelInterfaces: Set<String>) {
        var primaryDefault: String?
        var scopedDefault: String?
        var lowerHalfInterfaces: Set<String> = []
        var upperHalfInterfaces: Set<String> = []

        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let cols = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard cols.count >= 4 else { continue }
            let destination = String(cols[0])
            let flags = String(cols[2])
            let netif = String(cols[3])

            if destination == "Destination" || destination == "Internet:" || destination == "Routing" {
                continue
            }

            if destination == "default" {
                if !flags.contains("I") {
                    if primaryDefault == nil {
                        primaryDefault = netif
                    }
                } else if scopedDefault == nil {
                    scopedDefault = netif
                }
            } else if destination == "0/1" || destination == "0.0.0.0/1" {
                lowerHalfInterfaces.insert(netif)
            } else if destination == "128.0/1" || destination == "128.0.0.0/1" {
                upperHalfInterfaces.insert(netif)
            }
        }

        let splitInterfaces = lowerHalfInterfaces.intersection(upperHalfInterfaces)
        return (primaryDefault ?? scopedDefault, splitInterfaces)
    }

    /// Sub-millisecond fast-path VPN & route snapshot:
    /// 1. Reads UP VPN interfaces via `getifaddrs()` (< 0.5ms).
    /// 2. Reads primary IPv4 interface via `SCDynamicStore` (< 0.5ms).
    /// 3. Avoids spawning `netstat` when no VPN interface is UP or when `SCDynamicStore` already confirms a VPN primary route.
    /// 4. Falls back to `netstat -rn -f inet` (~15ms) only when a VPN interface is UP while primary interface is non-VPN
    ///    (to distinguish active `0/1`+`128.0/1` split-default VPNs from stale/disconnected tunnels).
    public static func captureSnapshot() async -> VPNRouteSnapshot {
        let interfaces = NetworkMonitorService.detectVPNInterfaces()
        let scPrimary = readPrimaryIPv4Interface()

        // Fast path 1: No VPN interface UP at all -> immediate disconnect detection (< 1ms)
        if interfaces.isEmpty {
            return VPNRouteSnapshot(
                vpnInterfaces: [],
                defaultRouteInterface: scPrimary,
                splitTunnelInterfaces: []
            )
        }

        // Fast path 2: SCDynamicStore already reports an active UP VPN interface as the primary route (< 1ms)
        let upNames = Set(interfaces.map(\.name))
        if let primary = scPrimary, isVPNInterfaceName(primary), upNames.contains(primary) {
            return VPNRouteSnapshot(
                vpnInterfaces: interfaces,
                defaultRouteInterface: primary,
                splitTunnelInterfaces: []
            )
        }

        // Fallback (~15ms): Inspect routing table for split-default (0/1 + 128.0/1) or utun default routes
        let netstatResult = await ShellRunner.run("/usr/sbin/netstat", arguments: ["-rn", "-f", "inet"], timeout: 1.5)
        let parsed = parseIPv4RoutingTable(netstatResult.stdout)
        return VPNRouteSnapshot(
            vpnInterfaces: interfaces,
            defaultRouteInterface: parsed.defaultInterface ?? scPrimary,
            splitTunnelInterfaces: parsed.splitTunnelInterfaces
        )
    }
}

public enum AutoKillSwitchEvaluator {
    /// Evaluates whether the Kill Switch should auto-trigger based on live VPN route state and verified public IP.
    public static func evaluate(
        autoProtectEnabled: Bool,
        killSwitchActive: Bool,
        requireActiveVPN: Bool,
        routeSnapshot: VPNRouteSnapshot,
        trustedPublicIP: String,
        verifiedPublicIP: String?
    ) -> AutoKillSwitchDecision {
        guard autoProtectEnabled, !killSwitchActive else {
            return .noAction
        }

        if requireActiveVPN && !routeSnapshot.hasActiveRoutedVPN {
            if routeSnapshot.vpnInterfaces.isEmpty {
                return .trigger(reason: "VPN tunnel dropped (no active VPN interface). Auto-triggering Kill Switch.")
            } else {
                let staleNames = routeSnapshot.vpnInterfaces.map(\.name).joined(separator: ", ")
                let defRoute = routeSnapshot.defaultRouteInterface ?? "none"
                return .trigger(reason: "VPN default route lost (traffic routing via \(defRoute); non-routed tunnel: \(staleNames)). Auto-triggering Kill Switch.")
            }
        }

        let expectedIP = trustedPublicIP.trimmingCharacters(in: .whitespacesAndNewlines)
        if !expectedIP.isEmpty, let currentIP = verifiedPublicIP, currentIP != expectedIP {
            return .trigger(reason: "Public IP (\(currentIP)) does not match trusted IP (\(expectedIP)). Auto-triggering Kill Switch.")
        }

        return .noAction
    }
}

/// Real-time dual-layer macOS network watcher combining:
/// 1. `SCDynamicStore` notifications on `State:/Network/Global/IPv4` and `State:/Network/Interface/.*/IPv4` (< 10ms latency)
/// 2. `NWPathMonitor` for path/gateway changes
/// Debounces bursts with a tiny 25ms window so Kill Switch reacts well under 1 second.
public final class NetworkPathWatcher {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.ipkillswitch.networkpathwatcher", qos: .userInteractive)
    private var debounceWorkItem: DispatchWorkItem?
    private var dynamicStore: SCDynamicStore?
    private var onChangeCallback: (@Sendable () -> Void)?
    private var isStarted = false

    public init() {}

    public func start(onChange: @escaping @Sendable () -> Void) {
        guard !isStarted else { return }
        isStarted = true
        onChangeCallback = onChange

        // Layer 1: NWPathMonitor
        monitor.pathUpdateHandler = { [weak self] _ in
            self?.scheduleNotification()
        }
        monitor.start(queue: queue)

        // Layer 2: SCDynamicStore for instant kernel routing/interface IPv4 changes
        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info else { return }
            let watcher = Unmanaged<NetworkPathWatcher>.fromOpaque(info).takeUnretainedValue()
            watcher.scheduleNotification()
        }

        if let store = SCDynamicStoreCreate(nil, "com.ipkillswitch.watcher" as CFString, callback, &context) {
            let keys = [
                "State:/Network/Global/IPv4" as CFString,
                "State:/Network/Global/IPv6" as CFString
            ] as CFArray
            let patterns = [
                "State:/Network/Interface/.*/IPv4" as CFString,
                "State:/Network/Service/.*/IPv4" as CFString
            ] as CFArray

            if SCDynamicStoreSetNotificationKeys(store, keys, patterns) {
                SCDynamicStoreSetDispatchQueue(store, queue)
                dynamicStore = store
            }
        }
    }

    private func scheduleNotification() {
        debounceWorkItem?.cancel()
        let callback = onChangeCallback
        let item = DispatchWorkItem {
            callback?()
        }
        debounceWorkItem = item
        queue.asyncAfter(deadline: .now() + 0.025, execute: item)
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        if let store = dynamicStore {
            SCDynamicStoreSetDispatchQueue(store, nil)
            dynamicStore = nil
        }
        monitor.cancel()
        onChangeCallback = nil
    }

    deinit {
        stop()
    }
}
