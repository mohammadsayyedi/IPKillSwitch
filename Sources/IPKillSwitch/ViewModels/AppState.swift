import Foundation
import SwiftUI
import AppKit

@MainActor
final class AppState: ObservableObject {
    // Navigation
    @Published var selectedTab: AppTab = .killSwitch

    // Kill Switch & Firewall State
    @Published var killSwitchActive: Bool = false
    @Published var isApplyingFirewall: Bool = false
    @Published var lastFirewallMessage: String? = nil

    @Published var killSwitchMode: KillSwitchMode = .strictVPNOnly {
        didSet { UserDefaults.standard.set(killSwitchMode.rawValue, forKey: "killSwitchMode") }
    }
    @Published var autoProtectEnabled: Bool = false {
        didSet { UserDefaults.standard.set(autoProtectEnabled, forKey: "autoProtectEnabled") }
    }
    @Published var requireActiveVPN: Bool = true {
        didSet { UserDefaults.standard.set(requireActiveVPN, forKey: "requireActiveVPN") }
    }
    @Published var allowLAN: Bool = true {
        didSet { UserDefaults.standard.set(allowLAN, forKey: "allowLAN") }
    }
    @Published var blockIPv6Leaks: Bool = true {
        didSet { UserDefaults.standard.set(blockIPv6Leaks, forKey: "blockIPv6Leaks") }
    }
    @Published var blockNonVPNDNS: Bool = true {
        didSet { UserDefaults.standard.set(blockNonVPNDNS, forKey: "blockNonVPNDNS") }
    }
    @Published var trustedPublicIP: String = "" {
        didSet { UserDefaults.standard.set(trustedPublicIP, forKey: "trustedPublicIP") }
    }
    @Published var allowedVPNEndpointIP: String = "" {
        didSet { UserDefaults.standard.set(allowedVPNEndpointIP, forKey: "allowedVPNEndpointIP") }
    }

    // Privileged Helper, Hotkey & Login Item
    @Published var helperInstalled: Bool = HelperService.isInstalled
    @Published var isManagingHelper: Bool = false
    @Published var launchAtLoginEnabled: Bool = HotkeyManager.isLaunchAtLoginEnabled
    @Published var globalHotkeyEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(globalHotkeyEnabled, forKey: "globalHotkeyEnabled")
            configureGlobalHotkey()
        }
    }
    @Published var notificationsEnabled: Bool = true {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: "notificationsEnabled") }
    }

    // Network, VPN, Wi-Fi Profile & Leak Test
    @Published var publicIPInfo: PublicIPInfo? = nil
    @Published var vpnInterfaces: [VPNInterfaceInfo] = []
    @Published var isCheckingIP: Bool = false
    @Published var lastIPCheckDate: Date? = nil
    @Published var ipCheckError: String? = nil

    @Published var currentWiFiSSID: String? = nil
    @Published var trustedWiFiSSIDs: Set<String> = [] {
        didSet { saveSet(trustedWiFiSSIDs, key: "trustedWiFiSSIDs") }
    }
    @Published var autoSwitchWiFiProfile: Bool = true {
        didSet { UserDefaults.standard.set(autoSwitchWiFiProfile, forKey: "autoSwitchWiFiProfile") }
    }
    @Published var activeNetworkProfile: NetworkProfileType = .homeTrusted

    @Published var leakTestReport: LeakTestReport? = nil
    @Published var isRunningLeakTest: Bool = false

    // Threat Monitor & Live Traffic State
    @Published var connections: [NetworkConnection] = []
    @Published var isMonitoring: Bool = true
    @Published var isScanning: Bool = false
    @Published var refreshInterval: Double = 3.0 {
        didSet { restartMonitorTimer() }
    }
    @Published var lastScanDate: Date? = nil
    @Published var currentUploadRateBps: Double = 0
    @Published var currentDownloadRateBps: Double = 0
    @Published var trafficHistory: [TrafficSample] = []

    // Interactive New-App Alert Mode & Per-App Firewall Rules
    @Published var interactiveAlertMode: Bool = false {
        didSet { UserDefaults.standard.set(interactiveAlertMode, forKey: "interactiveAlertMode") }
    }
    @Published var pendingAppAlerts: [NetworkConnection] = []
    @Published var appFirewallRules: [String: AppFirewallRule] = [:] {
        didSet { saveAppRules() }
    }

    // Rules, Blocklist (IP/CIDR), Allowlist, Threat Intel Feeds
    @Published var blockedIPs: Set<String> = [] {
        didSet { saveSet(blockedIPs, key: "blockedIPs") }
    }
    @Published var trustedProcesses: Set<String> = [] {
        didSet { saveSet(trustedProcesses, key: "trustedProcesses") }
    }
    @Published var threatFeedIPs: Set<String> = [
        "185.220.101.1",
        "45.155.205.233",
        "198.51.100.66"
    ] {
        didSet { saveSet(threatFeedIPs, key: "threatFeedIPs") }
    }
    @Published var threatFeedSources: [ThreatFeedSource] = ThreatIntelService.defaultSources {
        didSet { saveFeedSources() }
    }
    @Published var isSyncingThreatFeeds: Bool = false
    @Published var syncedFeedIndicators: Set<String> = []

    // Security Logs
    @Published var logs: [SecurityLogEntry] = []

    private let monitorService = NetworkMonitorService()
    private let realtimeNetwork = RealtimeNetworkService()
    private var monitorTimer: Timer?
    private var ipCheckTimer: Timer?
    private var previouslyAlertedIDs: Set<String> = []
    private var seenInteractiveProcesses: Set<String> = []
    private var hadActiveVPNPreviously: Bool = false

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
        var byPID: [Int32: UInt64] = [:]
        for conn in connections {
            byPID[conn.pid] = max(byPID[conn.pid] ?? 0, conn.bytesOut)
        }
        return byPID.values.reduce(0, +)
    }

    var combinedThreatIndicators: Set<String> {
        threatFeedIPs.union(syncedFeedIndicators)
    }

    var hasActiveVPN: Bool {
        !vpnInterfaces.isEmpty
    }

    var generatedPFRules: String {
        FirewallManager.generateRules(
            killSwitchActive: killSwitchActive,
            mode: killSwitchMode,
            allowLAN: allowLAN,
            blockIPv6Leaks: blockIPv6Leaks,
            blockNonVPNDNS: blockNonVPNDNS,
            vpnInterfaces: vpnInterfaces,
            allowedVPNEndpointIP: allowedVPNEndpointIP,
            blockedIPs: blockedIPs
        )
    }

    init() {
        loadPersistedState()
        setupNotifications()
        configureGlobalHotkey()
        startRealtimeNetworkWatcher()
        addLog(.info, category: "System", message: "IPKillSwitch v2.0 started (Real-time NWPathMonitor active).")
        startTimers()
        Task {
            await refreshNetworkStatus()
            await performConnectionScan()
        }
    }

    // MARK: - Persistence

    private func loadPersistedState() {
        let ud = UserDefaults.standard
        if let rawMode = ud.string(forKey: "killSwitchMode"), let mode = KillSwitchMode(rawValue: rawMode) {
            killSwitchMode = mode
        }
        autoProtectEnabled = ud.bool(forKey: "autoProtectEnabled")
        if ud.object(forKey: "requireActiveVPN") != nil { requireActiveVPN = ud.bool(forKey: "requireActiveVPN") }
        if ud.object(forKey: "allowLAN") != nil { allowLAN = ud.bool(forKey: "allowLAN") }
        if ud.object(forKey: "blockIPv6Leaks") != nil { blockIPv6Leaks = ud.bool(forKey: "blockIPv6Leaks") }
        if ud.object(forKey: "blockNonVPNDNS") != nil { blockNonVPNDNS = ud.bool(forKey: "blockNonVPNDNS") }
        if ud.object(forKey: "globalHotkeyEnabled") != nil { globalHotkeyEnabled = ud.bool(forKey: "globalHotkeyEnabled") }
        if ud.object(forKey: "notificationsEnabled") != nil { notificationsEnabled = ud.bool(forKey: "notificationsEnabled") }
        if ud.object(forKey: "autoSwitchWiFiProfile") != nil { autoSwitchWiFiProfile = ud.bool(forKey: "autoSwitchWiFiProfile") }
        interactiveAlertMode = ud.bool(forKey: "interactiveAlertMode")

        trustedPublicIP = ud.string(forKey: "trustedPublicIP") ?? ""
        allowedVPNEndpointIP = ud.string(forKey: "allowedVPNEndpointIP") ?? ""

        if let savedBlocked = ud.stringArray(forKey: "blockedIPs") { blockedIPs = Set(savedBlocked) }
        if let savedTrusted = ud.stringArray(forKey: "trustedProcesses") { trustedProcesses = Set(savedTrusted) }
        if let savedThreatFeed = ud.stringArray(forKey: "threatFeedIPs") { threatFeedIPs = Set(savedThreatFeed) }
        if let savedWiFi = ud.stringArray(forKey: "trustedWiFiSSIDs") { trustedWiFiSSIDs = Set(savedWiFi) }

        if let data = ud.data(forKey: "appFirewallRules"),
           let decoded = try? JSONDecoder().decode([String: AppFirewallRule].self, from: data) {
            appFirewallRules = decoded
        }
        if let data = ud.data(forKey: "threatFeedSources"),
           let decoded = try? JSONDecoder().decode([ThreatFeedSource].self, from: data),
           !decoded.isEmpty {
            threatFeedSources = decoded
        }
    }

    private func saveSet(_ set: Set<String>, key: String) {
        UserDefaults.standard.set(Array(set), forKey: key)
    }

    private func saveAppRules() {
        if let data = try? JSONEncoder().encode(appFirewallRules) {
            UserDefaults.standard.set(data, forKey: "appFirewallRules")
        }
    }

    private func saveFeedSources() {
        if let data = try? JSONEncoder().encode(threatFeedSources) {
            UserDefaults.standard.set(data, forKey: "threatFeedSources")
        }
    }

    // MARK: - Notifications, Hotkey & Real-Time Network Watcher

    private func setupNotifications() {
        let svc = NotificationService.shared
        svc.configure()
        svc.onBlockIP = { [weak self] ip in
            Task { @MainActor in await self?.blockIP(ip) }
        }
        svc.onKillProcess = { [weak self] pid, name in
            Task { @MainActor in await self?.killProcess(pid: pid, name: name) }
        }
        svc.onActivateKillSwitch = { [weak self] in
            Task { @MainActor in await self?.setKillSwitch(enabled: true) }
        }
    }

    private func configureGlobalHotkey() {
        if globalHotkeyEnabled {
            HotkeyManager.shared.registerToggleKillSwitchHotkey { [weak self] in
                Task { @MainActor in
                    guard let self = self else { return }
                    self.addLog(.warning, category: "Hotkey", message: "Emergency shortcut ⌘⇧K pressed — toggling Kill Switch.")
                    await self.setKillSwitch(enabled: !self.killSwitchActive)
                }
            }
        } else {
            HotkeyManager.shared.unregister()
        }
    }

    private func startRealtimeNetworkWatcher() {
        realtimeNetwork.start { [weak self] in
            Task { @MainActor in
                await self?.handleRealtimePathChange()
            }
        }
    }

    private func handleRealtimePathChange() async {
        let newVPNs = NetworkMonitorService.detectVPNInterfaces()
        let prevVPN = hadActiveVPNPreviously
        vpnInterfaces = newVPNs
        hadActiveVPNPreviously = !newVPNs.isEmpty

        evaluateWiFiProfile()

        // Instantaneous VPN drop detection (<50ms via NWPathMonitor)
        if prevVPN && newVPNs.isEmpty {
            addLog(.alert, category: "Real-Time Guard", message: "VPN tunnel interface dropped (detected instantaneously via NWPathMonitor).")
            if autoProtectEnabled && requireActiveVPN && !killSwitchActive {
                if notificationsEnabled {
                    NotificationService.shared.sendVPNAlert(
                        title: "VPN Dropped — Kill Switch Triggered",
                        body: "Your VPN interface disconnected. Outbound traffic is being blocked immediately."
                    )
                }
                await setKillSwitch(enabled: true)
            } else if notificationsEnabled {
                NotificationService.shared.sendVPNAlert(
                    title: "VPN Tunnel Disconnected",
                    body: "Your VPN connection dropped. Click to activate Kill Switch."
                )
            }
        } else if !prevVPN && !newVPNs.isEmpty {
            addLog(.info, category: "Real-Time Guard", message: "VPN tunnel connected (\(newVPNs.map(\.name).joined(separator: ", "))).")
            if killSwitchActive && killSwitchMode == .strictVPNOnly {
                await applyCurrentFirewallRules()
            }
        }
    }

    // MARK: - Wi-Fi Profiles

    func evaluateWiFiProfile() {
        let ssid = RealtimeNetworkService.currentWiFiSSID()
        let previousSSID = currentWiFiSSID
        currentWiFiSSID = ssid

        guard let ssid = ssid else { return }
        let isTrusted = trustedWiFiSSIDs.contains(ssid)
        let targetProfile: NetworkProfileType = isTrusted ? .homeTrusted : .publicUntrusted

        if targetProfile != activeNetworkProfile || previousSSID != ssid {
            activeNetworkProfile = targetProfile
            if autoSwitchWiFiProfile && targetProfile == .publicUntrusted && !trustedWiFiSSIDs.isEmpty {
                if !autoProtectEnabled {
                    autoProtectEnabled = true
                    addLog(.warning, category: "Wi-Fi Profile", message: "Joined untrusted Wi-Fi '\(ssid)' — switched to Public Profile and enabled Auto-Protect.")
                }
            }
        }
    }

    func toggleCurrentWiFiTrusted() {
        guard let ssid = currentWiFiSSID else { return }
        if trustedWiFiSSIDs.contains(ssid) {
            trustedWiFiSSIDs.remove(ssid)
            addLog(.info, category: "Wi-Fi Profile", message: "Removed '\(ssid)' from Trusted Wi-Fi networks.")
        } else {
            trustedWiFiSSIDs.insert(ssid)
            addLog(.info, category: "Wi-Fi Profile", message: "Marked Wi-Fi '\(ssid)' as Trusted / Home network.")
        }
        evaluateWiFiProfile()
    }

    // MARK: - Timers & Scanning

    private func startTimers() {
        restartMonitorTimer()
        ipCheckTimer?.invalidate()
        ipCheckTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshNetworkStatus()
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

    func refreshNetworkStatus() async {
        guard !isCheckingIP else { return }
        vpnInterfaces = NetworkMonitorService.detectVPNInterfaces()
        hadActiveVPNPreviously = !vpnInterfaces.isEmpty
        evaluateWiFiProfile()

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
            if let prev = previousIP, prev != info.ip {
                addLog(.warning, category: "Network", message: "Public IP changed from \(prev) to \(info.ip) (\(info.locationSummary)).")
            }
        } else {
            ipCheckError = killSwitchActive ? "Blocked by Kill Switch" : "Could not reach IP lookup servers"
        }

        await evaluateAutoKillSwitch()
    }

    private func evaluateAutoKillSwitch() async {
        guard autoProtectEnabled, !killSwitchActive else { return }

        if requireActiveVPN && !hasActiveVPN {
            addLog(.alert, category: "Kill Switch", message: "VPN tunnel dropped! Auto-triggering Kill Switch.")
            await setKillSwitch(enabled: true)
            return
        }

        let expectedIP = trustedPublicIP.trimmingCharacters(in: .whitespacesAndNewlines)
        if !expectedIP.isEmpty, let currentIP = publicIPInfo?.ip, currentIP != expectedIP {
            addLog(.alert, category: "Kill Switch", message: "Public IP (\(currentIP)) does not match trusted IP (\(expectedIP)). Auto-triggering Kill Switch.")
            await setKillSwitch(enabled: true)
        }
    }

    func performConnectionScan() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let output = await monitorService.scanConnections(
            trustedProcesses: trustedProcesses,
            appRules: appFirewallRules,
            threatFeedIPs: combinedThreatIndicators,
            blockedIPs: blockedIPs
        )
        connections = output.connections
        currentUploadRateBps = output.totalUploadRateBps
        currentDownloadRateBps = output.totalDownloadRateBps
        lastScanDate = Date()

        // Append live traffic chart sample (keep last 40 points)
        let sample = TrafficSample(
            timestamp: Date(),
            uploadKBps: output.totalUploadRateBps / 1024.0,
            downloadKBps: output.totalDownloadRateBps / 1024.0
        )
        trafficHistory.append(sample)
        if trafficHistory.count > 40 {
            trafficHistory.removeFirst(trafficHistory.count - 40)
        }

        // Enforce Per-App Block rules with autoKillOnViolation + Interactive Alert Mode + Threat Notifications
        for conn in output.connections {
            if let rule = appFirewallRules[conn.processName], rule.action == .block, rule.autoKillOnViolation {
                addLog(.alert, category: "App Firewall", message: "Auto-terminating blocked app \(conn.processName) (PID \(conn.pid)) connecting to \(conn.remoteIP).")
                await killProcess(pid: conn.pid, name: conn.processName)
                continue
            }

            if interactiveAlertMode,
               !ThreatAnalyzer.isPrivateOrLocalIP(conn.remoteIP),
               !conn.signatureStatus.isTrustedSignature,
               appFirewallRules[conn.processName] == nil,
               !trustedProcesses.contains(conn.processName),
               !seenInteractiveProcesses.contains(conn.processName) {
                seenInteractiveProcesses.insert(conn.processName)
                if !pendingAppAlerts.contains(where: { $0.processName == conn.processName }) {
                    pendingAppAlerts.append(conn)
                }
            }

            if conn.threatLevel >= .suspicious && !previouslyAlertedIDs.contains(conn.id) {
                previouslyAlertedIDs.insert(conn.id)
                let severity: LogSeverity = conn.threatLevel == .critical ? .alert : .warning
                let topReason = conn.threatReasons.first?.title ?? "Suspicious outbound behavior"
                addLog(
                    severity,
                    category: "Threat",
                    message: "[\(conn.threatLevel.rawValue.uppercased())] \(conn.processName) (PID \(conn.pid)) → \(conn.remoteIP):\(conn.remotePort) | Rate: \(conn.formattedOutRate) | \(topReason)"
                )
                if notificationsEnabled && conn.threatLevel == .critical {
                    NotificationService.shared.sendThreatNotification(connection: conn)
                }
            }
        }
    }

    // MARK: - Leak Test & Threat Intel Feeds

    func runLeakTest() async {
        guard !isRunningLeakTest else { return }
        isRunningLeakTest = true
        defer { isRunningLeakTest = false }

        vpnInterfaces = NetworkMonitorService.detectVPNInterfaces()
        let report = await LeakTestService.runLeakTest(vpnInterfaces: vpnInterfaces)
        leakTestReport = report
        let sev: LogSeverity = (report.ipv6Exposed || report.dnsLeakWarning || !report.vpnActive) ? .warning : .info
        addLog(sev, category: "Leak Test", message: report.summary)
    }

    func syncThreatFeeds() async {
        guard !isSyncingThreatFeeds else { return }
        isSyncingThreatFeeds = true
        defer { isSyncingThreatFeeds = false }

        let result = await ThreatIntelService.syncFeeds(threatFeedSources)
        threatFeedSources = result.updatedSources
        syncedFeedIndicators = result.fetchedIndicators

        if result.errors.isEmpty {
            addLog(.info, category: "Threat Intel", message: "Synced \(result.fetchedIndicators.count) malicious IPs & CIDRs from live threat feeds.")
        } else {
            addLog(.warning, category: "Threat Intel", message: "Synced \(result.fetchedIndicators.count) indicators with warnings: \(result.errors.joined(separator: "; "))")
        }
        await performConnectionScan()
    }

    func toggleFeedSource(id: String) {
        if let idx = threatFeedSources.firstIndex(where: { $0.id == id }) {
            threatFeedSources[idx].enabled.toggle()
        }
    }

    // MARK: - Privileged Helper & Login Item

    func installHelper() async {
        guard !isManagingHelper else { return }
        isManagingHelper = true
        defer { isManagingHelper = false }

        let result = await HelperService.install()
        helperInstalled = HelperService.isInstalled
        switch result {
        case .success(let msg):
            lastFirewallMessage = msg
            addLog(.info, category: "Helper", message: msg)
        case .failure(let err):
            lastFirewallMessage = err.localizedDescription
            addLog(.warning, category: "Helper", message: err.localizedDescription)
        }
    }

    func uninstallHelper() async {
        guard !isManagingHelper else { return }
        isManagingHelper = true
        defer { isManagingHelper = false }

        let result = await HelperService.uninstall()
        helperInstalled = HelperService.isInstalled
        switch result {
        case .success(let msg):
            lastFirewallMessage = msg
            addLog(.info, category: "Helper", message: msg)
        case .failure(let err):
            lastFirewallMessage = err.localizedDescription
            addLog(.warning, category: "Helper", message: err.localizedDescription)
        }
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        let res = HotkeyManager.setLaunchAtLogin(enabled: enabled)
        switch res {
        case .success:
            launchAtLoginEnabled = HotkeyManager.isLaunchAtLoginEnabled
            addLog(.info, category: "System", message: enabled ? "Enabled Launch at Login." : "Disabled Launch at Login.")
        case .failure(let err):
            launchAtLoginEnabled = HotkeyManager.isLaunchAtLoginEnabled
            addLog(.warning, category: "System", message: err.localizedDescription)
        }
    }

    // MARK: - Firewall & Kill Switch Actions

    func setKillSwitch(enabled: Bool) async {
        guard !isApplyingFirewall else { return }
        isApplyingFirewall = true
        defer { isApplyingFirewall = false }

        let result = await FirewallManager.applyRules(
            killSwitchActive: enabled,
            mode: killSwitchMode,
            allowLAN: allowLAN,
            blockIPv6Leaks: blockIPv6Leaks,
            blockNonVPNDNS: blockNonVPNDNS,
            vpnInterfaces: vpnInterfaces,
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
                message: enabled
                    ? "Kill Switch ACTIVATED (\(killSwitchMode.rawValue)) — unauthorized outbound traffic blocked."
                    : "Kill Switch DEACTIVATED — normal network access restored."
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
            mode: killSwitchMode,
            allowLAN: allowLAN,
            blockIPv6Leaks: blockIPv6Leaks,
            blockNonVPNDNS: blockNonVPNDNS,
            vpnInterfaces: vpnInterfaces,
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

    // MARK: - Per-App Policy & Threat Response Actions

    func setAppRule(processName: String, executablePath: String = "", action: AppFirewallAction, autoKill: Bool = false) async {
        let rule = AppFirewallRule(
            processName: processName,
            executablePath: executablePath,
            action: action,
            autoKillOnViolation: autoKill
        )
        appFirewallRules[processName] = rule
        pendingAppAlerts.removeAll { $0.processName == processName }
        addLog(action == .block ? .alert : .info, category: "App Firewall", message: "Set Per-App rule for '\(processName)': \(action.rawValue.uppercased()).")
        await performConnectionScan()
    }

    func removeAppRule(processName: String) async {
        appFirewallRules.removeValue(forKey: processName)
        addLog(.info, category: "App Firewall", message: "Removed Per-App rule for '\(processName)'.")
        await performConnectionScan()
    }

    func dismissAppAlert(processName: String) {
        pendingAppAlerts.removeAll { $0.processName == processName }
    }

    func blockIP(_ ip: String, applyImmediately: Bool = true) async {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard FirewallManager.isValidIPOrCIDR(trimmed) else {
            addLog(.warning, category: "Rules", message: "Invalid IP/CIDR ignored: \(ip)")
            return
        }
        blockedIPs.insert(trimmed)
        addLog(.alert, category: "Blocklist", message: "Blocked \(trimmed) in PF firewall.")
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
        } else if HelperService.isInstalled {
            let helperKill = await HelperService.runHelper(arguments: ["kill", "\(pid)"])
            if helperKill.exitCode == 0 {
                addLog(.alert, category: "Threat", message: "Terminated privileged process \(name) (PID \(pid)) via helper.")
            } else {
                addLog(.warning, category: "Threat", message: "Could not terminate \(name) (PID \(pid)).")
            }
        } else {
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
        pendingAppAlerts.removeAll { $0.processName == processName }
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

    func openVirusTotalHash(_ sha256: String) {
        guard let url = URL(string: "https://www.virustotal.com/gui/file/\(sha256)") else { return }
        NSWorkspace.shared.open(url)
    }

    func openVirusTotalIP(_ ip: String) {
        guard let url = URL(string: "https://www.virustotal.com/gui/ip-address/\(ip)") else { return }
        NSWorkspace.shared.open(url)
    }

    func openAbuseIPDB(_ ip: String) {
        guard let url = URL(string: "https://www.abuseipdb.com/check/\(ip)") else { return }
        NSWorkspace.shared.open(url)
    }

    func addThreatFeedIP(_ ip: String) {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard FirewallManager.isValidIPOrCIDR(trimmed) else { return }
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
