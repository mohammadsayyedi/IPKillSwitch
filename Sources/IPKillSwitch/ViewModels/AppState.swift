import Foundation
import SwiftUI
import AppKit

@MainActor
final class AppState: ObservableObject {
    // Navigation
    @Published var selectedTab: AppTab = .killSwitch

    // Kill Switch & Network State
    @Published var killSwitchActive: Bool = false
    @Published var isApplyingFirewall: Bool = false
    @Published var lastFirewallMessage: String? = nil
    @Published var passwordlessPFEnabled: Bool = false
    @Published var isConfiguringHelper: Bool = false

    @Published var autoProtectEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(autoProtectEnabled, forKey: "autoProtectEnabled")
            if autoProtectEnabled && !oldValue && !isLoadingPersistedState {
                Task { await checkVPNRouteAndEvaluate() }
            }
        }
    }
    @Published var requireActiveVPN: Bool = true {
        didSet {
            UserDefaults.standard.set(requireActiveVPN, forKey: "requireActiveVPN")
            if requireActiveVPN && !oldValue && autoProtectEnabled && !isLoadingPersistedState {
                Task { await checkVPNRouteAndEvaluate() }
            }
        }
    }
    @Published var allowLAN: Bool = true {
        didSet { UserDefaults.standard.set(allowLAN, forKey: "allowLAN") }
    }
    @Published var trustedPublicIP: String = "" {
        didSet { UserDefaults.standard.set(trustedPublicIP, forKey: "trustedPublicIP") }
    }
    @Published var allowedVPNEndpointIP: String = "" {
        didSet { UserDefaults.standard.set(allowedVPNEndpointIP, forKey: "allowedVPNEndpointIP") }
    }

    @Published var publicIPInfo: PublicIPInfo? = nil
    @Published var vpnInterfaces: [VPNInterfaceInfo] = []
    @Published var defaultRouteInterface: String? = nil
    @Published var activeRoutedVPNInterface: String? = nil
    @Published var isCheckingIP: Bool = false
    @Published var lastIPCheckDate: Date? = nil
    @Published var ipCheckError: String? = nil

    // Threat Monitor State
    @Published var connections: [NetworkConnection] = []
    @Published var isMonitoring: Bool = true
    @Published var isScanning: Bool = false
    @Published var refreshInterval: Double = 3.0 {
        didSet { restartMonitorTimer() }
    }
    @Published var lastScanDate: Date? = nil

    // Rules, Blocklist, Allowlist, Threat Feed
    @Published var blockedIPs: Set<String> = [] {
        didSet { saveSet(blockedIPs, key: "blockedIPs") }
    }
    @Published var trustedProcesses: Set<String> = [] {
        didSet { saveSet(trustedProcesses, key: "trustedProcesses") }
    }
    @Published var threatFeedIPs: Set<String> = [
        // Sample well-known test / C2 indicator IPs (user can add/remove freely)
        "185.220.101.1",
        "45.155.205.233",
        "198.51.100.66"
    ] {
        didSet { saveSet(threatFeedIPs, key: "threatFeedIPs") }
    }

    // Security Logs
    @Published var logs: [SecurityLogEntry] = []

    private let monitorService = NetworkMonitorService()
    private let pathWatcher = NetworkPathWatcher()
    private var monitorTimer: Timer?
    private var vpnCheckTimer: Timer?
    private var ipCheckTimer: Timer?
    private var previouslyAlertedIDs: Set<String> = []
    private var isCheckingVPNRoute: Bool = false
    private var pendingVPNRecheck: Bool = false
    private var isLoadingPersistedState: Bool = false
    private var backgroundActivity: NSObjectProtocol?
    private var lastVerifiedPublicIP: String? = nil

    // Computed KPIs
    var suspiciousCount: Int {
        connections.filter { $0.threatLevel == .suspicious }.count
    }

    var criticalCount: Int {
        connections.filter { $0.threatLevel == .critical }.count
    }

    var totalThreatCount: Int {
        suspiciousCount + criticalCount
    }

    var unsignedConnectionCount: Int {
        connections.filter { !$0.signatureStatus.isTrustedSignature && !ThreatAnalyzer.isPrivateOrLocalIP($0.remoteIP) }.count
    }

    var totalOutboundBytes: UInt64 {
        // Deduplicate by PID since nettop reports per-process cumulative bytes
        var byPID: [Int32: UInt64] = [:]
        for conn in connections {
            byPID[conn.pid] = max(byPID[conn.pid] ?? 0, conn.bytesOut)
        }
        return byPID.values.reduce(0, +)
    }

    var hasActiveVPN: Bool {
        activeRoutedVPNInterface != nil
    }

    var generatedPFRules: String {
        FirewallManager.generateRules(
            killSwitchActive: killSwitchActive,
            allowLAN: allowLAN,
            allowedVPNEndpointIP: allowedVPNEndpointIP,
            blockedIPs: blockedIPs
        )
    }

    init() {
        loadPersistedState()
        backgroundActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled],
            reason: "Monitoring VPN tunnel and routing table for IPKillSwitch"
        )
        addLog(.info, category: "System", message: "IPKillSwitch v\(AppVersion.current) & Threat Monitor started.")
        startTimers()
        startNetworkPathWatcher()
        Task {
            passwordlessPFEnabled = await FirewallManager.isPasswordlessPFEnabled()
            await refreshNetworkStatus()
            await performConnectionScan()
        }
    }

    private func loadPersistedState() {
        isLoadingPersistedState = true
        defer { isLoadingPersistedState = false }
        let ud = UserDefaults.standard
        autoProtectEnabled = ud.bool(forKey: "autoProtectEnabled")
        if ud.object(forKey: "requireActiveVPN") != nil {
            requireActiveVPN = ud.bool(forKey: "requireActiveVPN")
        }
        if ud.object(forKey: "allowLAN") != nil {
            allowLAN = ud.bool(forKey: "allowLAN")
        }
        trustedPublicIP = ud.string(forKey: "trustedPublicIP") ?? ""
        allowedVPNEndpointIP = ud.string(forKey: "allowedVPNEndpointIP") ?? ""

        if let savedBlocked = ud.stringArray(forKey: "blockedIPs") {
            blockedIPs = Set(savedBlocked)
        }
        if let savedTrusted = ud.stringArray(forKey: "trustedProcesses") {
            trustedProcesses = Set(savedTrusted)
        }
        if let savedThreatFeed = ud.stringArray(forKey: "threatFeedIPs") {
            threatFeedIPs = Set(savedThreatFeed)
        }
    }

    private func saveSet(_ set: Set<String>, key: String) {
        UserDefaults.standard.set(Array(set), forKey: key)
    }

    private func startTimers() {
        restartMonitorTimer()

        vpnCheckTimer?.invalidate()
        vpnCheckTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.checkVPNRouteAndEvaluate()
            }
        }
        if let vpnCheckTimer {
            RunLoop.main.add(vpnCheckTimer, forMode: .common)
        }

        ipCheckTimer?.invalidate()
        ipCheckTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshNetworkStatus()
            }
        }
        if let ipCheckTimer {
            RunLoop.main.add(ipCheckTimer, forMode: .common)
        }
    }

    private func startNetworkPathWatcher() {
        pathWatcher.start { [weak self] in
            Task { @MainActor in
                await self?.checkVPNRouteAndEvaluate(triggerSource: "Network path change")
            }
        }
    }

    func restartMonitorTimer() {
        monitorTimer?.invalidate()
        guard isMonitoring else { return }
        monitorTimer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.performConnectionScan()
            }
        }
    }

    func toggleMonitoring() {
        isMonitoring.toggle()
        if isMonitoring {
            restartMonitorTimer()
            Task { await performConnectionScan() }
            addLog(.info, category: "Monitor", message: "Live outbound threat monitoring resumed.")
        } else {
            monitorTimer?.invalidate()
            addLog(.info, category: "Monitor", message: "Live outbound threat monitoring paused.")
        }
    }

    /// Sub-second local-only check of VPN interfaces and IPv4 default route (zero network requests).
    /// Triggered immediately (< 25ms) by SCDynamicStore / NWPathMonitor and backed by a 500ms fallback timer.
    func checkVPNRouteAndEvaluate(triggerSource: String? = nil) async {
        if isCheckingVPNRoute {
            pendingVPNRecheck = true
            return
        }
        isCheckingVPNRoute = true
        defer { isCheckingVPNRoute = false }

        var currentSource = triggerSource
        repeat {
            pendingVPNRecheck = false
            let previousRouted = activeRoutedVPNInterface
            let snapshot = await VPNRouteAnalyzer.captureSnapshot()
            vpnInterfaces = snapshot.vpnInterfaces
            defaultRouteInterface = snapshot.defaultRouteInterface
            activeRoutedVPNInterface = snapshot.activeRoutedVPNInterface

            if let prev = previousRouted, snapshot.activeRoutedVPNInterface == nil {
                let sourceNote = currentSource.map { " (\($0))" } ?? ""
                addLog(.warning, category: "Network", message: "Active VPN route \(prev) dropped\(sourceNote). Default route is now \(snapshot.defaultRouteInterface ?? "none").")
            } else if previousRouted == nil, let current = snapshot.activeRoutedVPNInterface {
                addLog(.info, category: "Network", message: "Active VPN route detected on \(current).")
            }

            await evaluateAutoKillSwitch(snapshot: snapshot, verifiedPublicIP: lastVerifiedPublicIP)
            currentSource = "Queued path change"
        } while pendingVPNRecheck
    }

    func refreshNetworkStatus() async {
        // Always evaluate VPN tunnel & route drop FIRST — never wait on HTTP IP timeouts
        await checkVPNRouteAndEvaluate()

        guard !isCheckingIP else { return }
        isCheckingIP = true
        ipCheckError = nil
        defer {
            isCheckingIP = false
            lastIPCheckDate = Date()
        }

        let ipInfo = await NetworkMonitorService.fetchPublicIP()

        if let info = ipInfo {
            let previousIP = publicIPInfo?.ip
            publicIPInfo = info
            lastVerifiedPublicIP = info.ip
            if let prev = previousIP, prev != info.ip {
                addLog(.warning, category: "Network", message: "Public IP changed from \(prev) to \(info.ip) (\(info.locationSummary)).")
            }
        } else {
            lastVerifiedPublicIP = nil
            ipCheckError = killSwitchActive ? "Blocked by Kill Switch" : "Could not reach IP lookup servers"
        }

        let snapshot = await VPNRouteAnalyzer.captureSnapshot()
        vpnInterfaces = snapshot.vpnInterfaces
        defaultRouteInterface = snapshot.defaultRouteInterface
        activeRoutedVPNInterface = snapshot.activeRoutedVPNInterface
        await evaluateAutoKillSwitch(snapshot: snapshot, verifiedPublicIP: lastVerifiedPublicIP)
    }

    private func evaluateAutoKillSwitch(snapshot: VPNRouteSnapshot, verifiedPublicIP: String?) async {
        let decision = AutoKillSwitchEvaluator.evaluate(
            autoProtectEnabled: autoProtectEnabled,
            killSwitchActive: killSwitchActive,
            requireActiveVPN: requireActiveVPN,
            routeSnapshot: snapshot,
            trustedPublicIP: trustedPublicIP,
            verifiedPublicIP: verifiedPublicIP
        )

        switch decision {
        case .noAction:
            return
        case .trigger(let reason):
            addLog(.alert, category: "Kill Switch", message: reason)
            NSSound.beep()
            await setKillSwitch(enabled: true)
        }
    }

    func installPasswordlessHelper() async {
        guard !isConfiguringHelper else { return }
        isConfiguringHelper = true
        defer { isConfiguringHelper = false }

        let result = await FirewallManager.installPasswordlessHelper()
        switch result {
        case .success(let msg):
            passwordlessPFEnabled = await FirewallManager.isPasswordlessPFEnabled()
            lastFirewallMessage = msg
            addLog(.info, category: "Firewall", message: msg)
        case .failure(let error):
            lastFirewallMessage = error.localizedDescription
            addLog(.warning, category: "Firewall", message: "Passwordless helper setup failed: \(error.localizedDescription)")
        }
    }

    func uninstallPasswordlessHelper() async {
        guard !isConfiguringHelper else { return }
        isConfiguringHelper = true
        defer { isConfiguringHelper = false }

        let result = await FirewallManager.uninstallPasswordlessHelper()
        switch result {
        case .success(let msg):
            passwordlessPFEnabled = await FirewallManager.isPasswordlessPFEnabled()
            lastFirewallMessage = msg
            addLog(.info, category: "Firewall", message: msg)
        case .failure(let error):
            lastFirewallMessage = error.localizedDescription
            addLog(.warning, category: "Firewall", message: "Passwordless helper removal failed: \(error.localizedDescription)")
        }
    }

    func performConnectionScan() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let scanned = await monitorService.scanConnections(
            trustedProcesses: trustedProcesses,
            threatFeedIPs: threatFeedIPs,
            blockedIPs: blockedIPs
        )
        connections = scanned
        lastScanDate = Date()

        // Log newly detected suspicious/critical connections
        for conn in scanned where conn.threatLevel >= .suspicious {
            if !previouslyAlertedIDs.contains(conn.id) {
                previouslyAlertedIDs.insert(conn.id)
                let severity: LogSeverity = conn.threatLevel == .critical ? .alert : .warning
                let topReason = conn.threatReasons.first?.title ?? "Suspicious outbound behavior"
                addLog(
                    severity,
                    category: "Threat",
                    message: "[\(conn.threatLevel.rawValue.uppercased())] \(conn.processName) (PID \(conn.pid)) → \(conn.remoteIP):\(conn.remotePort) | Sent: \(conn.formattedBytesOut) | \(topReason)"
                )
            }
        }
    }

    // MARK: - Firewall & Kill Switch Actions

    func setKillSwitch(enabled: Bool) async {
        guard !isApplyingFirewall else { return }
        isApplyingFirewall = true
        defer { isApplyingFirewall = false }

        let result = await FirewallManager.applyRules(
            killSwitchActive: enabled,
            allowLAN: allowLAN,
            allowedVPNEndpointIP: allowedVPNEndpointIP,
            blockedIPs: blockedIPs
        )

        switch result {
        case .success(let msg):
            killSwitchActive = enabled
            lastFirewallMessage = msg
            addLog(
                enabled ? .alert : .info,
                category: "Kill Switch",
                message: enabled ? "Kill Switch ACTIVATED — all unauthorized outbound traffic blocked." : "Kill Switch DEACTIVATED — normal network access restored."
            )
        case .failure(let error):
            lastFirewallMessage = error.localizedDescription
            addLog(.warning, category: "Firewall", message: "Failed to update Kill Switch: \(error.localizedDescription)")
        }
    }

    func applyCurrentFirewallRules() async {
        guard !isApplyingFirewall else { return }
        isApplyingFirewall = true
        defer { isApplyingFirewall = false }

        let result = await FirewallManager.applyRules(
            killSwitchActive: killSwitchActive,
            allowLAN: allowLAN,
            allowedVPNEndpointIP: allowedVPNEndpointIP,
            blockedIPs: blockedIPs
        )
        switch result {
        case .success(let msg):
            lastFirewallMessage = msg
            addLog(.info, category: "Firewall", message: msg)
        case .failure(let error):
            lastFirewallMessage = error.localizedDescription
            addLog(.warning, category: "Firewall", message: "Firewall update failed: \(error.localizedDescription)")
        }
    }

    func emergencyFlushFirewall() async {
        isApplyingFirewall = true
        defer { isApplyingFirewall = false }

        let result = await FirewallManager.flushAllRules()
        switch result {
        case .success(let msg):
            killSwitchActive = false
            lastFirewallMessage = msg
            addLog(.warning, category: "Firewall", message: "Emergency flush completed: all IPKillSwitch rules cleared.")
        case .failure(let error):
            lastFirewallMessage = error.localizedDescription
            addLog(.warning, category: "Firewall", message: "Emergency flush failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Threat Response Actions

    func blockIP(_ ip: String, applyImmediately: Bool = true) async {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard FirewallManager.isValidIP(trimmed) else {
            addLog(.warning, category: "Rules", message: "Invalid IP address ignored: \(ip)")
            return
        }
        blockedIPs.insert(trimmed)
        addLog(.alert, category: "Blocklist", message: "Blocked IP \(trimmed).")
        if applyImmediately {
            await applyCurrentFirewallRules()
        }
        await performConnectionScan()
    }

    func unblockIP(_ ip: String) async {
        blockedIPs.remove(ip)
        addLog(.info, category: "Blocklist", message: "Removed \(ip) from blocklist.")
        await applyCurrentFirewallRules()
        await performConnectionScan()
    }

    func killProcess(pid: Int32, name: String) async {
        let result = await ShellRunner.run("/bin/kill", arguments: ["-9", "\(pid)"])
        if result.exitCode == 0 {
            addLog(.alert, category: "Threat", message: "Terminated process \(name) (PID \(pid)).")
        } else {
            // Try privileged kill if owned by root / another user
            let priv = await ShellRunner.runPrivileged("/bin/kill -9 \(pid)")
            if priv.exitCode == 0 {
                addLog(.alert, category: "Threat", message: "Terminated privileged process \(name) (PID \(pid)).")
            } else {
                addLog(.warning, category: "Threat", message: "Could not terminate \(name) (PID \(pid)): \(priv.stderr)")
            }
        }
        await performConnectionScan()
    }

    func trustProcess(_ processName: String) async {
        trustedProcesses.insert(processName)
        addLog(.info, category: "Allowlist", message: "Marked '\(processName)' as trusted.")
        await performConnectionScan()
    }

    func untrustProcess(_ processName: String) async {
        trustedProcesses.remove(processName)
        addLog(.info, category: "Allowlist", message: "Removed '\(processName)' from trusted list.")
        await performConnectionScan()
    }

    func revealInFinder(path: String) {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func addThreatFeedIP(_ ip: String) {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard FirewallManager.isValidIP(trimmed) else { return }
        threatFeedIPs.insert(trimmed)
        addLog(.info, category: "Threat Feed", message: "Added \(trimmed) to Threat Intelligence watchlist.")
        Task { await performConnectionScan() }
    }

    func removeThreatFeedIP(_ ip: String) {
        threatFeedIPs.remove(ip)
        Task { await performConnectionScan() }
    }

    func addLog(_ severity: LogSeverity, category: String, message: String) {
        let entry = SecurityLogEntry(severity: severity, category: category, message: message)
        logs.insert(entry, at: 0)
        if logs.count > 500 {
            logs.removeLast(logs.count - 500)
        }
    }

    func clearLogs() {
        logs.removeAll()
        previouslyAlertedIDs.removeAll()
    }

    func exportLogsAsText() -> String {
        let formatter = ISO8601DateFormatter()
        return logs.map {
            "[\(formatter.string(from: $0.timestamp))] [\($0.severity.rawValue.uppercased())] [\($0.category)] \($0.message)"
        }.joined(separator: "\n")
    }
}
