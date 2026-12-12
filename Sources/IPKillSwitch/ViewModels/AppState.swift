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

    @Published var autoProtectEnabled: Bool = false {
        didSet { UserDefaults.standard.set(autoProtectEnabled, forKey: "autoProtectEnabled") }
    }
    @Published var requireActiveVPN: Bool = true {
        didSet { UserDefaults.standard.set(requireActiveVPN, forKey: "requireActiveVPN") }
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

    // System Infrastructure & Daily Bandwidth Telemetry
    @Published var latestMetrics: SystemMetricsSnapshot = .empty
    @Published var metricsHistory: [SystemMetricsSnapshot] = []
    @Published var topCPUProcesses: [ProcessResourceInfo] = []
    @Published var topMemoryProcesses: [ProcessResourceInfo] = []
    @Published var dailyTelemetry: [DailyTelemetryRecord] = []
    @Published var todayTelemetry: DailyTelemetryRecord = DailyTelemetryRecord(dateKey: DailyTelemetryRecord.todayKey())
    @Published var behaviorEvents: [SystemBehaviorEvent] = []
    @Published var telemetryStoragePath: String = ""

    // In-App GitHub Releases Updater
    @Published var updateState: UpdateState = .idle
    @Published var showUpdateSheet: Bool = false
    let currentAppVersion: String = AppUpdaterService.currentVersion

    private let monitorService = NetworkMonitorService()
    private let systemMonitorService = SystemMonitorService()
    private let telemetryStore = TelemetryStore()
    private let updaterService = AppUpdaterService()
    private var monitorTimer: Timer?
    private var ipCheckTimer: Timer?
    private var telemetryTimer: Timer?
    private var telemetryTickCount: Int = 0
    private var previouslyAlertedIDs: Set<String> = []
    private var terminationObserver: NSObjectProtocol?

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
        !vpnInterfaces.isEmpty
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
        telemetryStoragePath = telemetryStore.storageURL.path
        syncTelemetryFromStore()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.telemetryStore.saveToDisk()
            }
        }
        addLog(.info, category: "System", message: "IPKillSwitch, Bandwidth & Infrastructure Monitor started.")
        startTimers()
        Task {
            await sampleSystemTelemetry()
            await refreshTopProcesses()
            await refreshNetworkStatus()
            await performConnectionScan()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await checkForUpdates(silent: true)
        }
    }

    private func loadPersistedState() {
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
        ipCheckTimer?.invalidate()
        ipCheckTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshNetworkStatus()
            }
        }
        telemetryTimer?.invalidate()
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.sampleSystemTelemetry()
            }
        }
    }

    func sampleSystemTelemetry() async {
        let sample = await systemMonitorService.sampleMetrics()
        latestMetrics = sample.snapshot
        metricsHistory.append(sample.snapshot)
        if metricsHistory.count > 90 {
            metricsHistory.removeFirst(metricsHistory.count - 90)
        }

        telemetryTickCount += 1
        if telemetryTickCount % 2 == 0 {
            await refreshTopProcesses()
        }

        let newEvents = telemetryStore.recordSample(
            sample,
            topCPUProcess: topCPUProcesses.first,
            topMemoryProcess: topMemoryProcesses.first
        )
        syncTelemetryFromStore()

        for event in newEvents {
            addLog(event.severity, category: "Infra", message: "[\(event.category.rawValue)] \(event.title) — \(event.detail)")
        }
    }

    func refreshTopProcesses() async {
        let (cpu, mem) = await systemMonitorService.fetchTopProcesses(limit: 8)
        topCPUProcesses = cpu
        topMemoryProcesses = mem
    }

    private func syncTelemetryFromStore() {
        todayTelemetry = telemetryStore.todayRecord
        dailyTelemetry = telemetryStore.sortedDailyRecords
        behaviorEvents = telemetryStore.behaviorEvents
    }

    func exportDailyTelemetryCSV() -> String {
        telemetryStore.exportDailyCSV()
    }

    func resetTodayTelemetry() {
        telemetryStore.resetToday()
        syncTelemetryFromStore()
        addLog(.info, category: "Telemetry", message: "Reset today's bandwidth & infrastructure counters.")
    }

    func clearTelemetryHistory() {
        telemetryStore.clearAllHistory()
        syncTelemetryFromStore()
        addLog(.warning, category: "Telemetry", message: "Cleared all daily bandwidth & infrastructure history.")
    }

    func clearBehaviorEvents() {
        telemetryStore.clearBehaviorEvents()
        syncTelemetryFromStore()
    }

    func revealTelemetryFileInFinder() {
        telemetryStore.saveToDisk()
        revealInFinder(path: telemetryStore.storageURL.path)
    }

    // MARK: - In-App GitHub Releases Updater

    var availableUpdateRelease: GitHubReleaseInfo? {
        if case .available(let release) = updateState {
            return release
        }
        return nil
    }

    func openUpdateChecker() {
        showUpdateSheet = true
        NSApplication.shared.activate(ignoringOtherApps: true)
        if case .idle = updateState {
            Task { await checkForUpdates(silent: false) }
        } else if case .upToDate = updateState {
            Task { await checkForUpdates(silent: false) }
        } else if case .failed = updateState {
            Task { await checkForUpdates(silent: false) }
        }
    }

    func checkForUpdates(silent: Bool = false) async {
        switch updateState {
        case .checking, .downloading, .installing:
            return
        default:
            break
        }

        if !silent {
            updateState = .checking
        }

        do {
            let release = try await updaterService.fetchLatestRelease()
            if AppUpdaterService.isNewerVersion(release.version, than: currentAppVersion) {
                updateState = .available(release)
                addLog(.info, category: "Updater", message: "New release available: v\(release.version) (current: v\(currentAppVersion)).")
            } else {
                if !silent {
                    updateState = .upToDate(currentVersion: currentAppVersion)
                }
            }
        } catch {
            if !silent {
                updateState = .failed(error.localizedDescription)
                addLog(.warning, category: "Updater", message: "Update check failed: \(error.localizedDescription)")
            }
        }
    }

    func installAvailableUpdate() async {
        guard case .available(let release) = updateState else { return }

        updateState = .downloading(progress: 0.0)
        addLog(.info, category: "Updater", message: "Downloading IPKillSwitch v\(release.version)...")

        do {
            let extractedAppURL = try await updaterService.downloadAndExtract(release: release) { [weak self] progress in
                Task { @MainActor in
                    self?.updateState = .downloading(progress: progress)
                }
            }

            updateState = .installing
            telemetryStore.saveToDisk()
            try updaterService.launchSwapAndRelaunch(newAppURL: extractedAppURL)
            addLog(.info, category: "Updater", message: "Installing v\(release.version) and relaunching...")
            try? await Task.sleep(nanoseconds: 300_000_000)
            NSApplication.shared.terminate(nil)
        } catch {
            updateState = .failed(error.localizedDescription)
            addLog(.warning, category: "Updater", message: "Update install failed: \(error.localizedDescription)")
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
