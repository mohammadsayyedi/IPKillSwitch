import Foundation
import Network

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

    /// Parses macOS `netstat -rn -f inet` output to determine the active global IPv4 default
    /// route interface and any VPN interfaces holding `0/1` + `128.0/1` split-default routes.
    public static func parseIPv4RoutingTable(_ output: String) -> (defaultInterface: String?, splitTunnelInterfaces: Set<String>) {
        var primaryDefault: String?
        var scopedDefault: String?
        var lowerHalfInterfaces: Set<String> = []
        var upperHalfInterfaces: Set<String> = []

        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let cols = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
            // Expected columns: Destination  Gateway  Flags  Netif  [Expire]
            guard cols.count >= 4 else { continue }
            let destination = String(cols[0])
            let flags = String(cols[2])
            let netif = String(cols[3])

            // Skip header rows
            if destination == "Destination" || destination == "Internet:" || destination == "Routing" {
                continue
            }

            if destination == "default" {
                // macOS marks interface-scoped backup routes with 'I' (IFSCOPE)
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

    /// Captures live VPN interfaces and IPv4 routing table on macOS.
    public static func captureSnapshot() async -> VPNRouteSnapshot {
        let interfaces = NetworkMonitorService.detectVPNInterfaces()
        let netstatResult = await ShellRunner.run("/usr/sbin/netstat", arguments: ["-rn", "-f", "inet"], timeout: 3.0)
        let parsed = parseIPv4RoutingTable(netstatResult.stdout)
        return VPNRouteSnapshot(
            vpnInterfaces: interfaces,
            defaultRouteInterface: parsed.defaultInterface,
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

/// Real-time macOS network path watcher powered by `NWPathMonitor`.
/// Triggers `onChange` within ~150ms whenever interfaces or routes change (e.g. VPN disconnect).
public final class NetworkPathWatcher {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.ipkillswitch.networkpathwatcher", qos: .userInitiated)
    private var debounceWorkItem: DispatchWorkItem?
    private var isStarted = false

    public init() {}

    public func start(onChange: @escaping @Sendable () -> Void) {
        guard !isStarted else { return }
        isStarted = true
        monitor.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            self.debounceWorkItem?.cancel()
            let item = DispatchWorkItem {
                onChange()
            }
            self.debounceWorkItem = item
            self.queue.asyncAfter(deadline: .now() + 0.15, execute: item)
        }
        monitor.start(queue: queue)
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        monitor.cancel()
    }

    deinit {
        stop()
    }
}
