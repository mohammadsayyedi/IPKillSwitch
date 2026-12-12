import Foundation
import SwiftUI
import AppKit
import ServiceManagement

@MainActor
final class AppState: ObservableObject {
    // Navigation
    @Published var selectedTab: AppTab = .killSwitch

    // Kill Switch & Network State
    @Published var killSwitchActive: Bool = false
    @Published var isApplyingFirewall: Bool = false
    @Published var lastFirewallMessage: String? = nil

    // Passwordless Helper State
    @Published var isHelperInstalled: Bool = false
    @Published var isManagingHelper: Bool = false

    // Core Kill Switch Options
    @Published var autoProtectEnabled: Bool = false {
        didSet { UserDefaults.standard.set(autoProtectEnabled, forKey: "autoProtectEnabled") }
    }
    @Published var requireActiveVPN: Bool = true {
        didSet { UserDefaults.standard.set(requireActiveVPN, forKey: "requireActiveVPN") }
    }
    @Published var strictVPNOnly: Bool = false {
        didSet { UserDefaults.standard.set(strictVPNOnly, forKey: "strictVPNOnly") }
    }
    @Published var allowLAN: Bool = true {
        didSet { UserDefaults.standard.set(allowLAN, forKey: "allowLAN") }
    }
    @Published var blockIPv6Leaks: Bool = false {
        didSet { UserDefaults.standard.set(blockIPv6Leaks, forKey: "blockIPv6Leaks") }
    }
    @Published var preventDNSLeaks: Bool = false {
        didSet { UserDefaults.standard.set(preventDNSLeaks, forKey: "preventDNSLeaks") }
    }
    @Published var trustedPublicIP: String = "" {
        didSet { UserDefaults.standard.set(trustedPublicIP, forKey: "trustedPublicIP") }
    }
    @Published var allowedVPNEndpointIP: String = "" {
        didSet { UserDefaults.standard.set(allowedVPNEndpointIP, forKey: "allowedVPNEndpointIP") }
    }

    // Live Network / VPN / DNS Leak Test
    @Published var publicIPInfo: PublicIPInfo? = nil
    @Published var vpnInterfaces: [VPNInterfaceInfo] = []
    @Published var currentSSID: String? = nil
    @Published var isCheckingIP: Bool = false
    @Published var lastIPCheckDate: Date? = nil
    @Published var ipCheckError: String? = nil
    @Published var isTestingDNSLeak: Bool = false
    @Published var dnsLeakResult: DNSLeakTestResult? = nil

    // Live Bandwidth Monitoring
    @Published var bandwidthHistory: [BandwidthSample] = []
    @Published var currentUploadRate: Double = 0
    @Published var currentDownloadRate: Double = 0
    @Published var showMenuBarSpeed: Bool = true {
        didSet { UserDefaults.standard.set(showMenuBarSpeed, forKey: "showMenuBarSpeed") }
    }

    // Threat Monitor State
    @Published var connections: [NetworkConnection] = []
    @Published var isMonitoring: Bool = true
    @Published var isScanning: Bool = false
    @Published var refreshInterval: Double = 3.0 {
        didSet { restartMonitorTimer() }
    }
    @Published var lastScanDate: Date? = nil
    @Published var autoBlockCriticalThreats: Bool = false {
        didSet { UserDefaults.standard.set(autoBlockCriticalThreats, forKey: "autoBlockCriticalThreats") }
    }
    @Published var notificationsEnabled: Bool = true {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: "notificationsEnabled") }
    }

    // Persistence Scanner State
    @Published var persistenceItems: [PersistenceItem] = []
    @Published var isScanningPersistence: Bool = false

    // Rules, Blocklist, Domains, Allowlist, Threat Feeds
    @Published var blockedIPs: Set<String> = [] {
        didSet { saveSet(blockedIPs, key: "blockedIPs") }
    }
    @Published var blockedDomains: Set<String> = [] {
        didSet { saveSet(blockedDomains, key: "blockedDomains") }
    }
    @Published var resolvedDomainIPs: [String: [String]] = [:]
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

    @Published var threatFeeds: [ThreatFeedSource] = ThreatFeedSource.defaults {
        didSet { saveCodable(threatFeeds, key: "threatFeeds") }
    }
    @Published var downloadedFeedEntries: Set<String> = []
    @Published var isUpdatingFeeds: Bool = false
    @Published var enforceFeedsInFirewall: Bool = false {
        didSet { UserDefaults.standard.set(enforceFeedsInFirewall, forKey: "enforceFeedsInFirewall") }
    }

    // Network Profiles
    @Published var networkProfiles: [NetworkProfile] = [] {
        didSet { saveCodable(networkProfiles, key: "networkProfiles") }
    }
    @Published var autoSwitchProfiles: Bool = true {
        didSet { UserDefaults.standard.set(autoSwitchProfiles, forKey: "autoSwitchProfiles") }
    }
    @Published var activeProfileName: String? = nil

    // System UX Options & Version
    let currentVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.7.0"
    @Published var latestGitHubVersion: String? = nil
    @Published var isCheckingUpdate: Bool = false
    @Published var launchAtLogin: Bool = false
    @Published var panicHotkeyEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(panicHotkeyEnabled, forKey: "panicHotkeyEnabled")
            configurePanicHotkey()
        }
    }

    var isUpdateAvailable: Bool {
        guard let latest = latestGitHubVersion else { return false }
        let cleanLatest = latest.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let cleanCurrent = currentVersion.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        return cleanLatest.compare(cleanCurrent, options: .numeric) == .orderedDescending
    }

    // Security Logs
    @Published var logs: [SecurityLogEntry] = []

    // Services & Timers
    private let monitorService = NetworkMonitorService()
    private let pathWatcher = NetworkPathWatcher()
    private var monitorTimer: Timer?
    private var ipCheckTimer: Timer?
    private var bandwidthTimer: Timer?
    private var feedTimer: Timer?
    private var previouslyAlertedIDs: Set<String> = []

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

    var suspiciousPersistenceCount: Int {
        persistenceItems.filter(\.isSuspicious).count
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

    var hasActiveVPN: Bool {
        !vpnInterfaces.isEmpty
    }

    var combinedThreatIntelSet: Set<String> {
        threatFeedIPs.union(downloadedFeedEntries)
    }

    var allEffectiveBlockedEntries: Set<String> {
        var entries = blockedIPs
        for ips in resolvedDomainIPs.values {
            entries.formUnion(ips)
        }
        if enforceFeedsInFirewall {
            entries.formUnion(downloadedFeedEntries)
        }
        return entries
    }

    var currentFirewallConfig: FirewallConfig {
        FirewallConfig(
            killSwitchActive: killSwitchActive,
            strictVPNOnly: strictVPNOnly,
            activeVPNInterfaces: vpnInterfaces.map(\.name),
            allowLAN: allowLAN,
            blockIPv6Leaks: blockIPv6Leaks,
            preventDNSLeaks: preventDNSLeaks,
            allowedVPNEndpointIP: allowedVPNEndpointIP,
            blockedEntries: allEffectiveBlockedEntries
        )
    }

    var generatedPFRules: String {
        FirewallManager.generateRules(config: currentFirewallConfig)
    }

    init() {
        loadPersistedState()
        downloadedFeedEntries = ThreatFeedService.loadCachedEntries(for: threatFeeds)
        isHelperInstalled = HelperManager.isInstalled
        refreshLaunchAtLoginStatus()

        setupNotifications()
        configurePanicHotkey()
        startPathWatcher()

        addLog(.info, category: "System", message: "IPKillSwitch started (\(downloadedFeedEntries.count) cached threat intel indicators loaded).")
        startTimers()

        Task {
            let helperOK = await HelperManager.verifyPasswordlessAccess()
            self.isHelperInstalled = helperOK
            await self.resolveAllBlockedDomains()
            await self.scanPersistence()
            await self.refreshNetworkStatus()
            await self.performConnectionScan()
            await self.checkForGitHubUpdates()
        }
    }

    // MARK: - Persistence & State Loading

    private func loadPersistedState() {
        let ud = UserDefaults.standard
        autoProtectEnabled = ud.bool(forKey: "autoProtectEnabled")
        if ud.object(forKey: "requireActiveVPN") != nil {
            requireActiveVPN = ud.bool(forKey: "requireActiveVPN")
        }
        strictVPNOnly = ud.bool(forKey: "strictVPNOnly")
        if ud.object(forKey: "allowLAN") != nil {
            allowLAN = ud.bool(forKey: "allowLAN")
        }
        blockIPv6Leaks = ud.bool(forKey: "blockIPv6Leaks")
        preventDNSLeaks = ud.bool(forKey: "preventDNSLeaks")
        trustedPublicIP = ud.string(forKey: "trustedPublicIP") ?? ""
        allowedVPNEndpointIP = ud.string(forKey: "allowedVPNEndpointIP") ?? ""
        autoBlockCriticalThreats = ud.bool(forKey: "autoBlockCriticalThreats")
        if ud.object(forKey: "notificationsEnabled") != nil {
            notificationsEnabled = ud.bool(forKey: "notificationsEnabled")
        }
        enforceFeedsInFirewall = ud.bool(forKey: "enforceFeedsInFirewall")
        if ud.object(forKey: "autoSwitchProfiles") != nil {
            autoSwitchProfiles = ud.bool(forKey: "autoSwitchProfiles")
        }
        if ud.object(forKey: "panicHotkeyEnabled") != nil {
            panicHotkeyEnabled = ud.bool(forKey: "panicHotkeyEnabled")
        }
        if ud.object(forKey: "showMenuBarSpeed") != nil {
            showMenuBarSpeed = ud.bool(forKey: "showMenuBarSpeed")
        }

        if let savedBlocked = ud.stringArray(forKey: "blockedIPs") {
            blockedIPs = Set(savedBlocked)
        }
        if let savedDomains = ud.stringArray(forKey: "blockedDomains") {
            blockedDomains = Set(savedDomains)
        }
        if let savedTrusted = ud.stringArray(forKey: "trustedProcesses") {
            trustedProcesses = Set(savedTrusted)
        }
        if let savedThreatFeed = ud.stringArray(forKey: "threatFeedIPs") {
            threatFeedIPs = Set(savedThreatFeed)
        }
        if let savedFeeds: [ThreatFeedSource] = loadCodable(key: "threatFeeds"), !savedFeeds.isEmpty {
            threatFeeds = savedFeeds
        }
        if let savedProfiles: [NetworkProfile] = loadCodable(key: "networkProfiles") {
            networkProfiles = savedProfiles
        }
    }

    private func saveSet(_ set: Set<String>, key: String) {
        UserDefaults.standard.set(Array(set), forKey: key)
    }

    private func saveCodable<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func loadCodable<T: Decodable>(key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Notifications, Hotkey, Launch at Login, Path Watcher

    private func setupNotifications() {
        NotificationManager.shared.setup()
        NotificationManager.shared.onBlockIPAction = { [weak self] ip in
            Task { @MainActor in
                await self?.blockIP(ip)
            }
        }
        NotificationManager.shared.onKillProcessAction = { [weak self] pid, name in
            Task { @MainActor in
                await self?.killProcess(pid: pid, name: name)
            }
        }
    }

    private func configurePanicHotkey() {
        if panicHotkeyEnabled {
            GlobalHotkeyManager.shared.register { [weak self] in
                guard let self else { return }
                NSSound.beep()
                Task { @MainActor in
                    let targetState = !self.killSwitchActive
                    self.addLog(.alert, category: "Hotkey", message: "Global Panic Hotkey (⌘⇧K) triggered — \(targetState ? "activating" : "deactivating") Kill Switch.")
                    await self.setKillSwitch(enabled: targetState)
                }
            }
        } else {
            GlobalHotkeyManager.shared.unregister()
        }
    }

    private func startPathWatcher() {
        currentSSID = NetworkPathWatcher.currentWiFiSSID()
        pathWatcher.onNetworkPathChanged = { [weak self] vpns, ssid, vpnDropped in
            guard let self else { return }
            let previousSSID = self.currentSSID
            self.vpnInterfaces = vpns
            self.currentSSID = ssid

            if vpnDropped {
                self.addLog(.alert, category: "Instant Guard", message: "VPN interface dropped instantaneously (NWPathMonitor).")
                if self.autoProtectEnabled && self.requireActiveVPN && !self.killSwitchActive {
                    Task { await self.setKillSwitch(enabled: true) }
                }
            }

            if ssid != previousSSID, let newSSID = ssid {
                self.addLog(.info, category: "Network", message: "Switched Wi-Fi network to '\(newSSID)'.")
                if self.autoSwitchProfiles {
                    self.applyNetworkProfile(for: newSSID)
                }
            }

            Task { await self.refreshNetworkStatus() }
        }
        pathWatcher.start()
    }

    func refreshLaunchAtLoginStatus() {
        if #available(macOS 13.0, *) {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                    addLog(.info, category: "System", message: "Registered IPKillSwitch to launch at login.")
                } else {
                    try SMAppService.mainApp.unregister()
                    addLog(.info, category: "System", message: "Disabled Launch at Login.")
                }
                refreshLaunchAtLoginStatus()
            } catch {
                addLog(.warning, category: "System", message: "Launch at Login update failed: \(error.localizedDescription)")
                refreshLaunchAtLoginStatus()
            }
        }
    }

    // MARK: - Timers

    private func startTimers() {
        restartMonitorTimer()

        ipCheckTimer?.invalidate()
        ipCheckTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshNetworkStatus()
            }
        }

        bandwidthTimer?.invalidate()
        bandwidthTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleBandwidth()
            }
        }

        // Auto-refresh Threat Feeds every 6 hours
        feedTimer?.invalidate()
        feedTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.updateThreatFeeds()
            }
        }
    }

    private func sampleBandwidth() {
        if let sample = pathWatcher.sampleBandwidthRate() {
            currentUploadRate = sample.uploadBytesPerSec
            currentDownloadRate = sample.downloadBytesPerSec
            bandwidthHistory.append(sample)
            if bandwidthHistory.count > 40 {
                bandwidthHistory.removeFirst(bandwidthHistory.count - 40)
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

    // MARK: - Helper Management

    func installPasswordlessHelper() async {
        guard !isManagingHelper else { return }
        isManagingHelper = true
        defer { isManagingHelper = false }

        let result = await HelperManager.installHelper()
        switch result {
        case .success(let msg):
            isHelperInstalled = await HelperManager.verifyPasswordlessAccess()
            lastFirewallMessage = msg
            addLog(.info, category: "Helper", message: msg)
        case .failure(let error):
            lastFirewallMessage = error.localizedDescription
            addLog(.warning, category: "Helper", message: error.localizedDescription)
        }
    }

    func uninstallPasswordlessHelper() async {
        guard !isManagingHelper else { return }
        isManagingHelper = true
        defer { isManagingHelper = false }

        let result = await HelperManager.uninstallHelper()
        switch result {
        case .success(let msg):
            isHelperInstalled = false
            lastFirewallMessage = msg
            addLog(.info, category: "Helper", message: msg)
        case .failure(let error):
            lastFirewallMessage = error.localizedDescription
            addLog(.warning, category: "Helper", message: error.localizedDescription)
        }
    }

    // MARK: - Network, IP, DNS Leak Test & Profiles

    func refreshNetworkStatus() async {
        guard !isCheckingIP else { return }
        vpnInterfaces = NetworkMonitorService.detectVPNInterfaces()
        currentSSID = NetworkPathWatcher.currentWiFiSSID()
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

    func runDNSLeakTest() async {
        guard !isTestingDNSLeak else { return }
        isTestingDNSLeak = true
        defer { isTestingDNSLeak = false }

        let result = await NetworkMonitorService.runDNSLeakTest(publicIPInfo: publicIPInfo, hasActiveVPN: hasActiveVPN)
        dnsLeakResult = result
        addLog(
            result.isLeakSuspected ? .alert : .info,
            category: "DNS Test",
            message: result.summary
        )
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

    func saveNetworkProfile(_ profile: NetworkProfile) {
        if let idx = networkProfiles.firstIndex(where: { $0.id == profile.id || $0.ssid.caseInsensitiveCompare(profile.ssid) == .orderedSame }) {
            networkProfiles[idx] = profile
        } else {
            networkProfiles.append(profile)
        }
        addLog(.info, category: "Profile", message: "Saved network profile for '\(profile.ssid)' (\(profile.trustLevel.rawValue)).")
        if let ssid = currentSSID, ssid.caseInsensitiveCompare(profile.ssid) == .orderedSame, autoSwitchProfiles {
            applyNetworkProfile(for: ssid)
        }
    }

    func deleteNetworkProfile(_ profile: NetworkProfile) {
        networkProfiles.removeAll { $0.id == profile.id }
    }

    func applyNetworkProfile(for ssid: String) {
        if let matched = networkProfiles.first(where: { $0.ssid.caseInsensitiveCompare(ssid) == .orderedSame }) {
            allowLAN = matched.allowLAN
            autoProtectEnabled = matched.autoProtect
            strictVPNOnly = matched.strictVPNOnly
            blockIPv6Leaks = matched.blockIPv6Leaks
            activeProfileName = "\(matched.ssid) (\(matched.trustLevel == .trusted ? "Trusted" : "Public"))"
            addLog(.info, category: "Profile", message: "Applied profile '\(matched.ssid)': LAN=\(matched.allowLAN), AutoProtect=\(matched.autoProtect), StrictVPN=\(matched.strictVPNOnly).")
            Task { await applyCurrentFirewallRules() }
        } else {
            activeProfileName = nil
        }
    }

    // MARK: - Connection Scan & Threat Response

    func performConnectionScan() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let scanned = await monitorService.scanConnections(
            trustedProcesses: trustedProcesses,
            threatFeedIPs: combinedThreatIntelSet,
            blockedIPs: blockedIPs,
            persistenceItems: persistenceItems
        )
        connections = scanned
        lastScanDate = Date()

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

                if conn.threatLevel == .critical {
                    if notificationsEnabled {
                        NotificationManager.shared.sendThreatNotification(connection: conn)
                    }
                    if autoBlockCriticalThreats && !blockedIPs.contains(conn.remoteIP) && !ThreatAnalyzer.isPrivateOrLocalIP(conn.remoteIP) {
                        addLog(.alert, category: "Auto-Block", message: "Auto-blocking critical threat IP \(conn.remoteIP) (\(conn.processName), score \(conn.threatScore)).")
                        await blockIP(conn.remoteIP, applyImmediately: true)
                    }
                }
            }
        }
    }

    // MARK: - Persistence Scanner

    func scanPersistence() async {
        guard !isScanningPersistence else { return }
        isScanningPersistence = true
        defer { isScanningPersistence = false }

        let items = await PersistenceScanner.scanAll()
        persistenceItems = items
        let susp = items.filter(\.isSuspicious).count
        addLog(
            susp > 0 ? .warning : .info,
            category: "Persistence",
            message: "Scanned \(items.count) persistence items (\(susp) suspicious)."
        )
    }

    func unloadPersistenceItem(_ item: PersistenceItem) async {
        let result = await PersistenceScanner.unloadItem(item)
        switch result {
        case .success(let msg):
            addLog(.alert, category: "Persistence", message: msg)
            await scanPersistence()
        case .failure(let err):
            addLog(.warning, category: "Persistence", message: err.localizedDescription)
        }
    }

    // MARK: - Firewall & Kill Switch Actions

    func setKillSwitch(enabled: Bool) async {
        guard !isApplyingFirewall else { return }
        isApplyingFirewall = true
        defer { isApplyingFirewall = false }

        var cfg = currentFirewallConfig
        cfg = FirewallConfig(
            killSwitchActive: enabled,
            strictVPNOnly: cfg.strictVPNOnly,
            activeVPNInterfaces: cfg.activeVPNInterfaces,
            allowLAN: cfg.allowLAN,
            blockIPv6Leaks: cfg.blockIPv6Leaks,
            preventDNSLeaks: cfg.preventDNSLeaks,
            allowedVPNEndpointIP: cfg.allowedVPNEndpointIP,
            blockedEntries: cfg.blockedEntries
        )

        let result = await FirewallManager.applyRules(config: cfg)

        switch result {
        case .success(let msg):
            killSwitchActive = enabled
            lastFirewallMessage = msg
            let detail = enabled
                ? "Kill Switch ACTIVATED — all unauthorized outbound traffic blocked."
                : "Kill Switch DEACTIVATED — normal network access restored."
            addLog(enabled ? .alert : .info, category: "Kill Switch", message: detail)
            if notificationsEnabled {
                NotificationManager.shared.sendKillSwitchNotification(active: enabled, reason: detail)
            }
        case .failure(let error):
            lastFirewallMessage = error.localizedDescription
            addLog(.warning, category: "Firewall", message: "Failed to update Kill Switch: \(error.localizedDescription)")
        }
    }

    func applyCurrentFirewallRules() async {
        guard !isApplyingFirewall else { return }
        isApplyingFirewall = true
        defer { isApplyingFirewall = false }

        let result = await FirewallManager.applyRules(config: currentFirewallConfig)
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
            strictVPNOnly = false
            lastFirewallMessage = msg
            addLog(.warning, category: "Firewall", message: "Emergency flush completed: all IPKillSwitch rules cleared.")
        case .failure(let error):
            lastFirewallMessage = error.localizedDescription
            addLog(.warning, category: "Firewall", message: "Emergency flush failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Blocklist (IP / CIDR / Domain) & Threat Feeds

    func blockIP(_ ipOrCIDR: String, applyImmediately: Bool = true) async {
        let trimmed = ipOrCIDR.trimmingCharacters(in: .whitespacesAndNewlines)
        guard FirewallManager.isValidIPOrCIDR(trimmed) else {
            addLog(.warning, category: "Rules", message: "Invalid IP or CIDR ignored: \(ipOrCIDR)")
            return
        }
        blockedIPs.insert(trimmed)
        addLog(.alert, category: "Blocklist", message: "Blocked \(trimmed).")
        if applyImmediately {
            await applyCurrentFirewallRules()
        }
        await performConnectionScan()
    }

    func unblockIP(_ ipOrCIDR: String) async {
        blockedIPs.remove(ipOrCIDR)
        addLog(.info, category: "Blocklist", message: "Removed \(ipOrCIDR) from blocklist.")
        await applyCurrentFirewallRules()
        await performConnectionScan()
    }

    func blockDomain(_ domain: String) async {
        let clean = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard FirewallManager.isValidDomain(clean) else {
            addLog(.warning, category: "Rules", message: "Invalid domain ignored: \(domain)")
            return
        }
        blockedDomains.insert(clean)
        let ips = await FirewallManager.resolveDomainToIPs(clean)
        resolvedDomainIPs[clean] = ips
        addLog(.alert, category: "Blocklist", message: "Blocked domain '\(clean)' (resolved to \(ips.count) IP(s): \(ips.joined(separator: ", "))).")
        await applyCurrentFirewallRules()
    }

    func unblockDomain(_ domain: String) async {
        blockedDomains.remove(domain)
        resolvedDomainIPs.removeValue(forKey: domain)
        addLog(.info, category: "Blocklist", message: "Removed domain '\(domain)' from blocklist.")
        await applyCurrentFirewallRules()
    }

    func resolveAllBlockedDomains() async {
        for domain in blockedDomains {
            let ips = await FirewallManager.resolveDomainToIPs(domain)
            resolvedDomainIPs[domain] = ips
        }
    }

    func updateThreatFeeds() async {
        guard !isUpdatingFeeds else { return }
        isUpdatingFeeds = true
        defer { isUpdatingFeeds = false }

        let (updated, entries) = await ThreatFeedService.updateFeeds(threatFeeds)
        threatFeeds = updated
        downloadedFeedEntries = entries
        addLog(.info, category: "Threat Feeds", message: "Updated Threat Intelligence feeds: \(entries.count) active indicators.")

        if enforceFeedsInFirewall {
            await applyCurrentFirewallRules()
        }
        await performConnectionScan()
    }

    func toggleThreatFeed(id: String, enabled: Bool) {
        if let idx = threatFeeds.firstIndex(where: { $0.id == id }) {
            threatFeeds[idx].isEnabled = enabled
            downloadedFeedEntries = ThreatFeedService.loadCachedEntries(for: threatFeeds)
            if enabled {
                Task { await updateThreatFeeds() }
            }
        }
    }

    // MARK: - Process Actions & External Lookups

    func killProcess(pid: Int32, name: String) async {
        let result = await ShellRunner.run("/bin/kill", arguments: ["-9", "\(pid)"])
        if result.exitCode == 0 {
            addLog(.alert, category: "Threat", message: "Terminated process \(name) (PID \(pid)).")
        } else if let helperRes = await HelperManager.runHelper(action: "kill", argument: "\(pid)"), helperRes.exitCode == 0 {
            addLog(.alert, category: "Threat", message: "Terminated privileged process \(name) (PID \(pid)) via Helper.")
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

    func openVirusTotalIP(_ ip: String) {
        if let url = URL(string: "https://www.virustotal.com/gui/ip-address/\(ip)") {
            NSWorkspace.shared.open(url)
        }
    }

    func openVirusTotalHash(_ sha256: String) {
        if let url = URL(string: "https://www.virustotal.com/gui/file/\(sha256)") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAbuseIPDB(_ ip: String) {
        if let url = URL(string: "https://www.abuseipdb.com/check/\(ip)") {
            NSWorkspace.shared.open(url)
        }
    }

    func openGitHubRepo() {
        if let url = URL(string: "https://github.com/mohammadsayyedi/IPKillSwitch/releases") {
            NSWorkspace.shared.open(url)
        }
    }

    func checkForGitHubUpdates() async {
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }

        // Try /releases/latest first
        if let url = URL(string: "https://api.github.com/repos/mohammadsayyedi/IPKillSwitch/releases/latest") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 5.0
            req.setValue("IPKillSwitch-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tag = json["tag_name"] as? String {
                latestGitHubVersion = tag
                return
            }
        }

        // Fallback to /tags
        if let url = URL(string: "https://api.github.com/repos/mohammadsayyedi/IPKillSwitch/tags?per_page=10") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 5.0
            req.setValue("IPKillSwitch-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                let tags = arr.compactMap { $0["name"] as? String }
                if let newest = tags.max(by: {
                    $0.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                        .compare($1.trimmingCharacters(in: CharacterSet(charactersIn: "vV")), options: .numeric) == .orderedAscending
                }) {
                    latestGitHubVersion = newest
                }
            }
        }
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

    // MARK: - Backup & Export (Rules JSON + Logs TXT/JSON/CSV)

    func exportRulesJSON() -> Data? {
        let payload = RulesBackupPayload(
            version: 2,
            exportedAt: Date(),
            blockedIPs: blockedIPs.sorted(),
            blockedDomains: blockedDomains.sorted(),
            trustedProcesses: trustedProcesses.sorted(),
            threatFeedIPs: threatFeedIPs.sorted(),
            networkProfiles: networkProfiles
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(payload)
    }

    func importRulesJSON(data: Data) async -> Bool {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(RulesBackupPayload.self, from: data) else {
            addLog(.warning, category: "Backup", message: "Failed to parse rules backup JSON.")
            return false
        }
        blockedIPs.formUnion(payload.blockedIPs.filter { FirewallManager.isValidIPOrCIDR($0) })
        blockedDomains.formUnion(payload.blockedDomains.filter { FirewallManager.isValidDomain($0) })
        trustedProcesses.formUnion(payload.trustedProcesses)
        threatFeedIPs.formUnion(payload.threatFeedIPs.filter { FirewallManager.isValidIPOrCIDR($0) })
        for profile in payload.networkProfiles {
            saveNetworkProfile(profile)
        }
        await resolveAllBlockedDomains()
        addLog(.info, category: "Backup", message: "Imported rules backup (\(payload.blockedIPs.count) IPs/CIDRs, \(payload.blockedDomains.count) domains, \(payload.trustedProcesses.count) trusted processes).")
        await applyCurrentFirewallRules()
        return true
    }

    func addLog(_ severity: LogSeverity, category: String, message: String) {
        let entry = SecurityLogEntry(severity: severity, category: category, message: message)
        logs.insert(entry, at: 0)
        if logs.count > 1000 {
            logs.removeLast(logs.count - 1000)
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

    func exportLogsAsCSV() -> String {
        let formatter = ISO8601DateFormatter()
        var lines = ["timestamp,severity,category,message"]
        for entry in logs {
            let escaped = entry.message.replacingOccurrences(of: "\"", with: "\"\"")
            lines.append("\"\(formatter.string(from: entry.timestamp))\",\"\(entry.severity.rawValue)\",\"\(entry.category)\",\"\(escaped)\"")
        }
        return lines.joined(separator: "\n")
    }

    func exportLogsAsJSON() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(logs)
    }
}
