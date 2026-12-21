import Foundation
import Network
import SystemConfiguration
import Darwin

struct VPNRouteSnapshot: Equatable, Sendable {
    let vpnInterfaces: [String]
    let defaultRouteInterface: String?
    let splitTunnelInterfaces: Set<String>

    init(
        vpnInterfaces: [String],
        defaultRouteInterface: String?,
        splitTunnelInterfaces: Set<String> = []
    ) {
        self.vpnInterfaces = vpnInterfaces
        self.defaultRouteInterface = defaultRouteInterface
        self.splitTunnelInterfaces = splitTunnelInterfaces
    }

    /// Returns the VPN interface that is BOTH up with an IPv4 address AND actively carrying
    /// outbound internet traffic (either as the global default route or via `0/1` + `128.0/1` split-default routes).
    var activeRoutedVPNInterface: String? {
        let upSet = Set(vpnInterfaces)

        if let def = defaultRouteInterface,
           VPNRouteAnalyzer.isVPNInterfaceName(def),
           upSet.contains(def) {
            return def
        }

        if let split = splitTunnelInterfaces.sorted().first(where: { upSet.contains($0) && VPNRouteAnalyzer.isVPNInterfaceName($0) }) {
            return split
        }

        return nil
    }

    var hasActiveRoutedVPN: Bool {
        activeRoutedVPNInterface != nil
    }
}

enum VPNRouteAnalyzer {
    static func isVPNInterfaceName(_ name: String) -> Bool {
        name.hasPrefix("utun")
            || name.hasPrefix("ipsec")
            || name.hasPrefix("ppp")
            || name.hasPrefix("wg")
            || name.hasPrefix("tun")
            || name.hasPrefix("tap")
    }

    /// Reads UP VPN tunnel interfaces with non-link-local IPv4 addresses via `getifaddrs()` (< 0.5ms).
    static func detectActiveVPNInterfaceNames() -> [String] {
        var names = Set<String>()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            if isUp,
               isVPNInterfaceName(name),
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostBuffer)
                    if !ip.hasPrefix("169.254.") {
                        names.insert(name)
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return names.sorted()
    }

    /// Reads the current global IPv4 primary interface directly from macOS SystemConfiguration (< 1ms, zero subprocesses).
    static func readPrimaryIPv4Interface() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "com.ipkillswitch.fastroute" as CFString, nil, nil),
              let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let primary = dict["PrimaryInterface"] as? String,
              !primary.isEmpty else {
            return nil
        }
        return primary
    }

    /// Parses macOS `netstat -rn -f inet` output for the active global IPv4 default route
    /// and any VPN interfaces holding `0/1` + `128.0/1` split-default routes.
    static func parseIPv4RoutingTable(_ output: String) -> (defaultInterface: String?, splitTunnelInterfaces: Set<String>) {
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

    /// Fast synchronous routing table lookup used only when a VPN interface is UP while `SCDynamicStore`
    /// reports a non-VPN primary interface (to distinguish active `0/1`+`128.0/1` split-default VPNs from stale tunnels).
    private static func readNetstatIPv4Sync() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        process.arguments = ["-rn", "-f", "inet"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    /// Sub-millisecond fast-path VPN & route snapshot (< 1ms when VPN dropped or primary route is VPN; ~15ms for split-tunnel check).
    static func captureFastSnapshot(vpnInterfaces overrideInterfaces: [String]? = nil) -> VPNRouteSnapshot {
        let interfaces = overrideInterfaces ?? detectActiveVPNInterfaceNames()
        let scPrimary = readPrimaryIPv4Interface()

        // Fast path 1: No VPN interface UP at all -> immediate disconnect detection (< 1ms)
        if interfaces.isEmpty {
            return VPNRouteSnapshot(
                vpnInterfaces: [],
                defaultRouteInterface: scPrimary,
                splitTunnelInterfaces: []
            )
        }

        // Fast path 2: SCDynamicStore already confirms an active UP VPN interface is primary (< 1ms)
        let upSet = Set(interfaces)
        if let primary = scPrimary, isVPNInterfaceName(primary), upSet.contains(primary) {
            return VPNRouteSnapshot(
                vpnInterfaces: interfaces,
                defaultRouteInterface: primary,
                splitTunnelInterfaces: []
            )
        }

        // Fallback (~15ms): Inspect routing table for split-default (0/1 + 128.0/1) or utun default routes
        let parsed = parseIPv4RoutingTable(readNetstatIPv4Sync())
        return VPNRouteSnapshot(
            vpnInterfaces: interfaces,
            defaultRouteInterface: parsed.defaultInterface ?? scPrimary,
            splitTunnelInterfaces: parsed.splitTunnelInterfaces
        )
    }

    /// Evaluates whether the protected VPN connection dropped compared to the armed baseline.
    /// Catches:
    /// 1. Complete VPN teardown (`vpnActive` went `true -> false`)
    /// 2. Default route reverting to `en0` while a stale `utun*` still holds an IPv4 address
    /// 3. The specific active routed VPN interface from baseline disappearing while another unrelated `utun*` stays up
    ///
    /// When `isWithinConnectGracePeriod` is true (initial VPN handshake / reconnect stabilization),
    /// transient route flickers or `utun` handoffs are suppressed so the app doesn't flap or false-trigger.
    static func didVPNRouteDrop(
        baselineVPNActive: Bool,
        baselineActiveVPNInterface: String?,
        current: VPNRouteSnapshot,
        isWithinConnectGracePeriod: Bool = false
    ) -> Bool {
        guard baselineVPNActive else { return false }
        if isWithinConnectGracePeriod {
            return false
        }
        if !current.hasActiveRoutedVPN {
            return true
        }
        if let baselineIface = baselineActiveVPNInterface,
           current.activeRoutedVPNInterface != baselineIface {
            return true
        }
        return false
    }

    /// Returns true when protection should automatically re-arm after a manual network restore
    /// once a routed VPN tunnel becomes active again.
    static func shouldAutoRearmOnVPNReconnect(
        protectionState: ProtectionState,
        pendingAutoArmOnVPNReconnect: Bool,
        current: VPNRouteSnapshot
    ) -> Bool {
        protectionState == .disarmed && pendingAutoArmOnVPNReconnect && current.hasActiveRoutedVPN
    }

    /// If protection was armed before a VPN connected (`baseline.vpnActive == false`),
    /// promotes the baseline once an active routed VPN tunnel comes up so any subsequent drop triggers Kill Switch.
    /// Resets `publicIP` to `"—"` so the VPN's newly assigned public IP is adopted as the baseline instead of
    /// falsely triggering a public IP change against the pre-VPN ISP IP.
    static func promoteBaselineIfVPNConnected(
        baseline: NetworkSnapshot,
        current: VPNRouteSnapshot,
        localInfo: LocalNetworkInfo? = nil
    ) -> NetworkSnapshot {
        guard !baseline.vpnActive, current.hasActiveRoutedVPN else {
            return baseline
        }
        var promoted = baseline
        promoted.vpnActive = true
        promoted.vpnInterfaces = current.vpnInterfaces
        promoted.activeVPNInterface = current.activeRoutedVPNInterface
        promoted.publicIP = "—"
        if let localInfo {
            promoted.localIP = localInfo.localIP
            promoted.gatewayIP = localInfo.gatewayIP
            promoted.dnsServers = localInfo.dnsServers
            promoted.interfaceName = localInfo.interfaceName
            promoted.systemProxy = localInfo.systemProxy
        }
        return promoted
    }

    /// Syncs transient VPN handshake updates (new `utun` interface, DNS, gateway, local IP, or first VPN public IP)
    /// into the armed baseline while inside the initial VPN connect/reconnect stabilization window.
    static func syncBaselineDuringStabilization(
        baseline: NetworkSnapshot,
        routeSnapshot: VPNRouteSnapshot? = nil,
        localInfo: LocalNetworkInfo? = nil,
        newPublicIP: String? = nil
    ) -> NetworkSnapshot {
        var updated = baseline
        if let routeSnapshot, routeSnapshot.hasActiveRoutedVPN {
            updated.vpnActive = true
            updated.vpnInterfaces = routeSnapshot.vpnInterfaces
            updated.activeVPNInterface = routeSnapshot.activeRoutedVPNInterface
        }
        if let localInfo {
            updated.localIP = localInfo.localIP
            updated.gatewayIP = localInfo.gatewayIP
            updated.dnsServers = localInfo.dnsServers
            updated.interfaceName = localInfo.interfaceName
            updated.systemProxy = localInfo.systemProxy
            if localInfo.vpnActive {
                updated.vpnActive = true
                updated.vpnInterfaces = localInfo.vpnInterfaces
                updated.activeVPNInterface = localInfo.activeVPNInterface
            }
        }
        if let newPublicIP, newPublicIP != "—" {
            updated.publicIP = newPublicIP
        }
        return updated
    }
}

/// Real-time dual-layer macOS network watcher combining:
/// 1. `SCDynamicStore` notifications on IPv4/IPv6 global routes, per-interface IPv4, and system proxies (< 10ms)
/// 2. `NWPathMonitor` for path/gateway transitions
/// Uses a 25ms debounce on a `.userInteractive` queue so Kill Switch reacts well under 1 second.
final class FastNetworkEventWatcher {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.ipkillswitch.fastwatcher", qos: .userInteractive)
    private var debounceWorkItem: DispatchWorkItem?
    private var dynamicStore: SCDynamicStore?
    private var onChangeCallback: (() -> Void)?
    private var isStarted = false

    func start(onChange: @escaping () -> Void) {
        guard !isStarted else { return }
        isStarted = true
        onChangeCallback = onChange

        monitor.pathUpdateHandler = { [weak self] _ in
            self?.scheduleNotification()
        }
        monitor.start(queue: queue)

        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info else { return }
            let watcher = Unmanaged<FastNetworkEventWatcher>.fromOpaque(info).takeUnretainedValue()
            watcher.scheduleNotification()
        }

        if let store = SCDynamicStoreCreate(nil, "com.ipkillswitch.fastwatcher" as CFString, callback, &context) {
            let keys = [
                "State:/Network/Global/IPv4" as CFString,
                "State:/Network/Global/IPv6" as CFString,
                "State:/Network/Global/Proxies" as CFString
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
        let item = DispatchWorkItem { [weak self] in
            self?.onChangeCallback?()
        }
        debounceWorkItem = item
        queue.asyncAfter(deadline: .now() + 0.025, execute: item)
    }

    func stop() {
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
