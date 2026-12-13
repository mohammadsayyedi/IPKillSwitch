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
    @Published var blockIPv6: Bool = false {
        didSet { UserDefaults.standard.set(blockIPv6, forKey: "blockIPv6") }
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

    // Preferences: Language, Menu Bar, Notifications, Launch at Login
    @Published var language: AppLanguage = .english {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "appLanguage") }
    }
    @Published var menuBarDisplayMode: MenuBarDisplayMode = .speed {
        didSet { UserDefaults.standard.set(menuBarDisplayMode.rawValue, forKey: "menuBarDisplayMode") }
    }
    @Published var notificationsEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: "notificationsEnabled")
            if notificationsEnabled {
                NotificationService.requestPermissionIfNeeded()
            }
        }
    }
    @Published var launchAtLogin: Bool = false
    @Published var launchAtLoginMessage: String? = nil

    // World Clock & Weather State (Iran & Canada + Custom Cities)
    @Published var customCities: [WeatherCity] = [] {
        didSet { saveCustomCities() }
    }
    @Published var selectedIranCityID: String = "tehran" {
        didSet {
            UserDefaults.standard.set(selectedIranCityID, forKey: "selectedIranCityID")
            if isInitialized && oldValue != selectedIranCityID {
                Task { await refreshWeather(for: .iran) }
            }
        }
    }
    @Published var selectedCanadaCityID: String = "toronto" {
        didSet {
            UserDefaults.standard.set(selectedCanadaCityID, forKey: "selectedCanadaCityID")
            if isInitialized && oldValue != selectedCanadaCityID {
                Task { await refreshWeather(for: .canada) }
            }
        }
    }
    @Published var iranWeather: CityWeatherInfo? = nil
    @Published var canadaWeather: CityWeatherInfo? = nil
    @Published var isLoadingIranWeather: Bool = false
    @Published var isLoadingCanadaWeather: Bool = false
    @Published var iranWeatherError: String? = nil
    @Published var canadaWeatherError: String? = nil
    @Published var lastWeatherUpdate: Date? = nil

    // Live Currency Rates
    @Published var currencyRates: CurrencyRatesInfo? = nil
    @Published var isLoadingCurrency: Bool = false
    @Published var currencyError: String? = nil

    // Live Bandwidth, Ping & Leak Check
    @Published var downloadBytesPerSec: Double = 0
    @Published var uploadBytesPerSec: Double = 0
    @Published var speedHistory: [NetworkSpeedSample] = []
    @Published var pingMs: Double? = nil
    @Published var isCheckingPing: Bool = false
    @Published var leakReport: LeakCheckReport? = nil
    @Published var isCheckingLeaks: Bool = false

    // Pro Tools: System Health, Wi-Fi Guard, DNS Switcher, Auto-Quit Apps, Ping Matrix, Global Hotkey
    @Published var systemHealth: SystemHealthInfo? = nil
    @Published var currentWiFiSSID: String? = nil
    @Published var trustedWiFiSSIDs: Set<String> = [] {
        didSet { saveSet(trustedWiFiSSIDs, key: "trustedWiFiSSIDs") }
    }
    @Published var untrustedWiFiGuardEnabled: Bool = false {
        didSet { UserDefaults.standard.set(untrustedWiFiGuardEnabled, forKey: "untrustedWiFiGuardEnabled") }
    }
    @Published var untrustedWiFiAutoKillSwitch: Bool = false {
        didSet { UserDefaults.standard.set(untrustedWiFiAutoKillSwitch, forKey: "untrustedWiFiAutoKillSwitch") }
    }
    @Published var activeDNSPreset: DNSPreset = .dhcp
    @Published var isApplyingDNS: Bool = false
    @Published var lastDNSMessage: String? = nil

    @Published var autoQuitAppsEnabled: Bool = false {
        didSet { UserDefaults.standard.set(autoQuitAppsEnabled, forKey: "autoQuitAppsEnabled") }
    }
    @Published var autoQuitAppNames: [String] = ["Transmission", "qBittorrent"] {
        didSet { UserDefaults.standard.set(autoQuitAppNames, forKey: "autoQuitAppNames") }
    }

    @Published var pingTargets: [PingTargetResult] = []
    @Published var customPingHosts: [String] = [] {
        didSet { UserDefaults.standard.set(customPingHosts, forKey: "customPingHosts") }
    }
    @Published var isRunningPingMatrix: Bool = false

    @Published var globalHotkeyEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(globalHotkeyEnabled, forKey: "globalHotkeyEnabled")
            updateGlobalHotkeyRegistration()
        }
    }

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
    private let systemTools = SystemToolsService()
    private var monitorTimer: Timer?
    private var ipCheckTimer: Timer?
    private var weatherTimer: Timer?
    private var speedTimer: Timer?
    private var previouslyAlertedIDs: Set<String> = []
    private var lastAlertedUntrustedSSID: String? = nil
    private var isInitialized: Bool = false
    private var lastByteSample: (rx: UInt64, tx: UInt64, time: Date)? = nil
    private var speedTickCount: Int = 0

    var isCurrentWiFiTrusted: Bool {
        guard let ssid = currentWiFiSSID, !ssid.isEmpty else { return true }
        return trustedWiFiSSIDs.contains(ssid)
    }

    var topBandwidthApps: [AppBandwidthSummary] {
        var byPID: [Int32: AppBandwidthSummary] = [:]
        for conn in connections {
            if let existing = byPID[conn.pid] {
                if (conn.bytesOut + conn.bytesIn) > existing.totalBytes {
                    byPID[conn.pid] = AppBandwidthSummary(
                        id: "\(conn.pid)",
                        processName: conn.processName,
                        pid: conn.pid,
                        bytesOut: conn.bytesOut,
                        bytesIn: conn.bytesIn,
                        executablePath: conn.executablePath
                    )
                }
            } else {
                byPID[conn.pid] = AppBandwidthSummary(
                    id: "\(conn.pid)",
                    processName: conn.processName,
                    pid: conn.pid,
                    bytesOut: conn.bytesOut,
                    bytesIn: conn.bytesIn,
                    executablePath: conn.executablePath
                )
            }
        }
        return byPID.values
            .filter { $0.totalBytes > 0 }
            .sorted { $0.totalBytes > $1.totalBytes }
            .prefix(5)
            .map { $0 }
    }

    // World Clock & Weather Computed Properties
    var availableIranCities: [WeatherCity] {
        WeatherCity.iranCities + customCities.filter { $0.country == .iran }
    }

    var availableCanadaCities: [WeatherCity] {
        WeatherCity.canadaCities + customCities.filter { $0.country == .canada }
    }

    var selectedIranCity: WeatherCity {
        WeatherCity.iranCity(id: selectedIranCityID, custom: customCities)
    }

    var selectedCanadaCity: WeatherCity {
        WeatherCity.canadaCity(id: selectedCanadaCityID, custom: customCities)
    }

    var isLoadingWeather: Bool {
        isLoadingIranWeather || isLoadingCanadaWeather
    }

    func menuBarSummaryText(at date: Date = Date()) -> String? {
        switch menuBarDisplayMode {
        case .iconOnly:
            return nil
        case .speed:
            let down = NetworkDiagnosticsService.formatSpeed(downloadBytesPerSec, compact: true)
            let up = NetworkDiagnosticsService.formatSpeed(uploadBytesPerSec, compact: true)
            return "↓\(down) ↑\(up)"
        case .iranCanadaTime:
            let df = DateFormatter()
            df.dateFormat = "HH:mm"
            df.timeZone = selectedIranCity.timeZone
            let ir = df.string(from: date)
            df.timeZone = selectedCanadaCity.timeZone
            let ca = df.string(from: date)
            return "🇮🇷\(ir) 🇨🇦\(ca)"
        case .weather:
            let irTemp = iranWeather?.formattedTemperature ?? "--"
            let caTemp = canadaWeather?.formattedTemperature ?? "--"
            return "🇮🇷\(irTemp) 🇨🇦\(caTemp)"
        }
    }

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
            blockedIPs: blockedIPs,
            blockIPv6: blockIPv6
        )
    }

    init() {
        loadPersistedState()
        launchAtLogin = LaunchAtLoginService.isEnabled
        if notificationsEnabled {
            NotificationService.requestPermissionIfNeeded()
        }
        systemHealth = systemTools.readSystemHealth()
        isInitialized = true
        updateGlobalHotkeyRegistration()
        addLog(.info, category: "System", message: "IPKillSwitch & Threat Monitor started.")
        startTimers()
        Task {
            await refreshNetworkStatus()
            await performConnectionScan()
        }
        Task {
            await refreshWeather()
            await refreshCurrencyRates()
        }
        Task {
            await refreshPing()
            await runLeakCheck()
            await refreshWiFiSSID()
            await runPingMatrix()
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
        blockIPv6 = ud.bool(forKey: "blockIPv6")
        trustedPublicIP = ud.string(forKey: "trustedPublicIP") ?? ""
        allowedVPNEndpointIP = ud.string(forKey: "allowedVPNEndpointIP") ?? ""

        if let langRaw = ud.string(forKey: "appLanguage"), let lang = AppLanguage(rawValue: langRaw) {
            language = lang
        }
        if let modeRaw = ud.string(forKey: "menuBarDisplayMode"), let mode = MenuBarDisplayMode(rawValue: modeRaw) {
            menuBarDisplayMode = mode
        }
        if ud.object(forKey: "notificationsEnabled") != nil {
            notificationsEnabled = ud.bool(forKey: "notificationsEnabled")
        }
        if ud.object(forKey: "globalHotkeyEnabled") != nil {
            globalHotkeyEnabled = ud.bool(forKey: "globalHotkeyEnabled")
        }

        if let savedWiFi = ud.stringArray(forKey: "trustedWiFiSSIDs") {
            trustedWiFiSSIDs = Set(savedWiFi)
        }
        untrustedWiFiGuardEnabled = ud.bool(forKey: "untrustedWiFiGuardEnabled")
        untrustedWiFiAutoKillSwitch = ud.bool(forKey: "untrustedWiFiAutoKillSwitch")
        autoQuitAppsEnabled = ud.bool(forKey: "autoQuitAppsEnabled")
        if let savedQuitApps = ud.stringArray(forKey: "autoQuitAppNames") {
            autoQuitAppNames = savedQuitApps
        }
        if let savedPingHosts = ud.stringArray(forKey: "customPingHosts") {
            customPingHosts = savedPingHosts
        }

        if let data = ud.data(forKey: "customWeatherCities"),
           let decoded = try? JSONDecoder().decode([WeatherCity].self, from: data) {
            customCities = decoded
        }

        if let savedIranCity = ud.string(forKey: "selectedIranCityID"),
           availableIranCities.contains(where: { $0.id == savedIranCity }) {
            selectedIranCityID = savedIranCity
        }
        if let savedCanadaCity = ud.string(forKey: "selectedCanadaCityID"),
           availableCanadaCities.contains(where: { $0.id == savedCanadaCity }) {
            selectedCanadaCityID = savedCanadaCity
        }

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

    private func saveCustomCities() {
        if let data = try? JSONEncoder().encode(customCities) {
            UserDefaults.standard.set(data, forKey: "customWeatherCities")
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
                await self?.refreshPing()
                await self?.refreshWiFiSSID()
            }
        }
        weatherTimer?.invalidate()
        weatherTimer = Timer.scheduledTimer(withTimeInterval: 900.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshWeather()
                await self?.refreshCurrencyRates()
            }
        }
        speedTimer?.invalidate()
        let initialBytes = NetworkDiagnosticsService.readInterfaceBytes()
        lastByteSample = (initialBytes.rx, initialBytes.tx, Date())
        speedTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleNetworkSpeed()
            }
        }
    }

    private func sampleNetworkSpeed() {
        let now = Date()
        let current = NetworkDiagnosticsService.readInterfaceBytes()
        if let prev = lastByteSample {
            let dt = now.timeIntervalSince(prev.time)
            if dt > 0.2 {
                let rxDelta = current.rx >= prev.rx ? Double(current.rx - prev.rx) : 0
                let txDelta = current.tx >= prev.tx ? Double(current.tx - prev.tx) : 0
                downloadBytesPerSec = rxDelta / dt
                uploadBytesPerSec = txDelta / dt
                speedHistory.append(NetworkSpeedSample(
                    timestamp: now,
                    downloadBytesPerSec: downloadBytesPerSec,
                    uploadBytesPerSec: uploadBytesPerSec
                ))
                if speedHistory.count > 30 {
                    speedHistory.removeFirst(speedHistory.count - 30)
                }
            }
        }
        lastByteSample = (current.rx, current.tx, now)

        speedTickCount += 1
        if speedTickCount % 2 == 0 {
            systemHealth = systemTools.readSystemHealth()
        }
    }

    // MARK: - Pro Tools Actions (Wi-Fi Guard, DNS Switcher, Auto-Quit, Ping Matrix, Hotkey, Backup)

    func updateGlobalHotkeyRegistration() {
        if globalHotkeyEnabled {
            GlobalHotkeyService.shared.register { [weak self] in
                guard let self = self else { return }
                Task { @MainActor in
                    await self.setKillSwitch(enabled: !self.killSwitchActive)
                    self.sendNotification(
                        title: L10n.t("Kill Switch Toggled (⌘⇧K)", "تغییر وضعیت Kill Switch (⌘⇧K)", self.language),
                        body: self.killSwitchActive
                            ? L10n.t("Kill Switch is now ACTIVE.", "Kill Switch اکنون فعال است.", self.language)
                            : L10n.t("Network access restored.", "دسترسی شبکه بازگردانده شد.", self.language)
                    )
                }
            }
        } else {
            GlobalHotkeyService.shared.unregister()
        }
    }

    func refreshWiFiSSID() async {
        let ssid = await SystemToolsService.detectCurrentWiFiSSID()
        currentWiFiSSID = ssid

        if untrustedWiFiGuardEnabled, let ssid = ssid, !ssid.isEmpty, !trustedWiFiSSIDs.contains(ssid) {
            if lastAlertedUntrustedSSID != ssid {
                lastAlertedUntrustedSSID = ssid
                addLog(.warning, category: "Wi-Fi Guard", message: "Connected to untrusted Wi-Fi network: '\(ssid)'.")
                sendNotification(
                    title: L10n.t("Untrusted Wi-Fi Detected", "وای‌فای ناشناس شناسایی شد", language),
                    body: L10n.t("Connected to '\(ssid)'. Verify your VPN is active.", "به شبکه '\(ssid)' متصل شدید. از فعال بودن VPN مطمئن شوید.", language)
                )
                if untrustedWiFiAutoKillSwitch && !hasActiveVPN && !killSwitchActive {
                    addLog(.alert, category: "Wi-Fi Guard", message: "Auto-triggering Kill Switch on untrusted Wi-Fi '\(ssid)' (no active VPN).")
                    await setKillSwitch(enabled: true)
                }
            }
        } else {
            lastAlertedUntrustedSSID = nil
        }
    }

    func trustCurrentWiFi() {
        guard let ssid = currentWiFiSSID, !ssid.isEmpty else { return }
        trustedWiFiSSIDs.insert(ssid)
        addLog(.info, category: "Wi-Fi Guard", message: "Added '\(ssid)' to Trusted Wi-Fi networks.")
    }

    func removeTrustedWiFi(_ ssid: String) {
        trustedWiFiSSIDs.remove(ssid)
    }

    func applyDNSPreset(_ preset: DNSPreset) async {
        guard !isApplyingDNS else { return }
        isApplyingDNS = true
        lastDNSMessage = nil
        defer { isApplyingDNS = false }

        let result = await SystemToolsService.applyDNSPreset(preset)
        switch result {
        case .success(let msg):
            activeDNSPreset = preset
            lastDNSMessage = msg
            addLog(.info, category: "DNS", message: msg)
            await runLeakCheck()
        case .failure(let error):
            lastDNSMessage = error.localizedDescription
            addLog(.warning, category: "DNS", message: error.localizedDescription)
        }
    }

    func runPingMatrix() async {
        guard !isRunningPingMatrix else { return }
        isRunningPingMatrix = true
        defer { isRunningPingMatrix = false }
        pingTargets = await SystemToolsService.runPingMatrix(customHosts: customPingHosts)
    }

    func addCustomPingHost(_ host: String) {
        let trimmed = host
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .components(separatedBy: "/").first ?? ""
        guard !trimmed.isEmpty, !customPingHosts.contains(trimmed) else { return }
        customPingHosts.append(trimmed)
        Task { await runPingMatrix() }
    }

    func removeCustomPingHost(_ host: String) {
        customPingHosts.removeAll { $0 == host }
        pingTargets.removeAll { $0.host == host && $0.isCustom }
    }

    func addAutoQuitApp(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !autoQuitAppNames.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { return }
        autoQuitAppNames.append(trimmed)
    }

    func removeAutoQuitApp(_ name: String) {
        autoQuitAppNames.removeAll { $0 == name }
    }

    func triggerAutoQuitAppsNow() {
        let closed = SystemToolsService.quitApps(named: autoQuitAppNames)
        if !closed.isEmpty {
            addLog(.alert, category: "Auto-Quit", message: "Auto-closed sensitive apps: \(closed.joined(separator: ", ")).")
        }
    }

    func exportConfigJSON() -> Data? {
        let config = IPKillSwitchBackupConfig(
            autoProtectEnabled: autoProtectEnabled,
            requireActiveVPN: requireActiveVPN,
            allowLAN: allowLAN,
            blockIPv6: blockIPv6,
            trustedPublicIP: trustedPublicIP,
            allowedVPNEndpointIP: allowedVPNEndpointIP,
            blockedIPs: Array(blockedIPs).sorted(),
            trustedProcesses: Array(trustedProcesses).sorted(),
            threatFeedIPs: Array(threatFeedIPs).sorted(),
            selectedIranCityID: selectedIranCityID,
            selectedCanadaCityID: selectedCanadaCityID,
            customCities: customCities,
            language: language.rawValue,
            menuBarDisplayMode: menuBarDisplayMode.rawValue,
            notificationsEnabled: notificationsEnabled,
            globalHotkeyEnabled: globalHotkeyEnabled,
            trustedWiFiSSIDs: Array(trustedWiFiSSIDs).sorted(),
            untrustedWiFiGuardEnabled: untrustedWiFiGuardEnabled,
            untrustedWiFiAutoKillSwitch: untrustedWiFiAutoKillSwitch,
            autoQuitAppsEnabled: autoQuitAppsEnabled,
            autoQuitAppNames: autoQuitAppNames,
            customPingHosts: customPingHosts
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(config)
    }

    func importConfigJSON(_ data: Data) -> Result<String, Error> {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let cfg = try decoder.decode(IPKillSwitchBackupConfig.self, from: data)
            autoProtectEnabled = cfg.autoProtectEnabled
            requireActiveVPN = cfg.requireActiveVPN
            allowLAN = cfg.allowLAN
            blockIPv6 = cfg.blockIPv6
            trustedPublicIP = cfg.trustedPublicIP
            allowedVPNEndpointIP = cfg.allowedVPNEndpointIP
            blockedIPs = Set(cfg.blockedIPs)
            trustedProcesses = Set(cfg.trustedProcesses)
            threatFeedIPs = Set(cfg.threatFeedIPs)
            customCities = cfg.customCities
            selectedIranCityID = cfg.selectedIranCityID
            selectedCanadaCityID = cfg.selectedCanadaCityID
            if let lang = AppLanguage(rawValue: cfg.language) { language = lang }
            if let mode = MenuBarDisplayMode(rawValue: cfg.menuBarDisplayMode) { menuBarDisplayMode = mode }
            notificationsEnabled = cfg.notificationsEnabled
            globalHotkeyEnabled = cfg.globalHotkeyEnabled
            trustedWiFiSSIDs = Set(cfg.trustedWiFiSSIDs)
            untrustedWiFiGuardEnabled = cfg.untrustedWiFiGuardEnabled
            untrustedWiFiAutoKillSwitch = cfg.untrustedWiFiAutoKillSwitch
            autoQuitAppsEnabled = cfg.autoQuitAppsEnabled
            autoQuitAppNames = cfg.autoQuitAppNames
            customPingHosts = cfg.customPingHosts
            addLog(.info, category: "Backup", message: "Configuration imported successfully.")
            Task {
                await refreshWeather()
                await runPingMatrix()
            }
            return .success(L10n.t("Configuration restored successfully.", "تنظیمات با موفقیت بازیابی شد.", language))
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Custom Cities, Currency, Ping, Leaks, Notifications, Launch at Login

    func addCustomCity(from result: GeocodingCityResult, targetCountry: WeatherCountry) {
        let city = WeatherCity(
            id: "\(targetCountry.rawValue.lowercased())_\(result.id)",
            name: result.name,
            country: targetCountry,
            latitude: result.latitude,
            longitude: result.longitude,
            timeZoneIdentifier: result.timeZoneIdentifier,
            isCustom: true
        )
        if !customCities.contains(where: { $0.id == city.id }) {
            customCities.append(city)
        }
        switch targetCountry {
        case .iran:
            selectedIranCityID = city.id
        case .canada:
            selectedCanadaCityID = city.id
        }
    }

    func removeCustomCity(id: String) {
        customCities.removeAll { $0.id == id }
        if selectedIranCityID == id {
            selectedIranCityID = WeatherCity.iranCities[0].id
        }
        if selectedCanadaCityID == id {
            selectedCanadaCityID = WeatherCity.canadaCities[0].id
        }
    }

    func refreshCurrencyRates() async {
        guard !isLoadingCurrency else { return }
        isLoadingCurrency = true
        currencyError = nil
        defer { isLoadingCurrency = false }

        if let rates = await CurrencyService.fetchRates() {
            currencyRates = rates
        } else {
            currencyError = killSwitchActive
                ? L10n.t("Blocked by Kill Switch", "مسدود توسط Kill Switch", language)
                : L10n.t("Rates unavailable", "نرخ ارز در دسترس نیست", language)
        }
    }

    func refreshPing() async {
        guard !isCheckingPing else { return }
        isCheckingPing = true
        defer { isCheckingPing = false }
        pingMs = await NetworkDiagnosticsService.measurePingMs()
    }

    func runLeakCheck() async {
        guard !isCheckingLeaks else { return }
        isCheckingLeaks = true
        defer { isCheckingLeaks = false }
        leakReport = await NetworkDiagnosticsService.runLeakCheck()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginMessage = nil
        switch LaunchAtLoginService.setEnabled(enabled) {
        case .success(let actual):
            launchAtLogin = actual
        case .failure(let error):
            launchAtLogin = LaunchAtLoginService.isEnabled
            launchAtLoginMessage = error.localizedDescription
        }
    }

    func sendNotification(title: String, body: String) {
        guard notificationsEnabled else { return }
        NotificationService.send(title: title, body: body)
    }

    // MARK: - World Clock & Weather Actions

    func refreshWeather() async {
        async let iranTask: Void = refreshWeather(for: .iran)
        async let canadaTask: Void = refreshWeather(for: .canada)
        _ = await (iranTask, canadaTask)
    }

    func refreshWeather(for country: WeatherCountry) async {
        switch country {
        case .iran:
            let city = selectedIranCity
            isLoadingIranWeather = true
            iranWeatherError = nil
            let info = await WeatherService.fetchWeather(for: city)
            // Ignore stale response if user switched city mid-flight
            guard selectedIranCityID == city.id else {
                isLoadingIranWeather = false
                return
            }
            if let info = info {
                iranWeather = info
                lastWeatherUpdate = Date()
            } else {
                iranWeatherError = killSwitchActive ? "Blocked by Kill Switch" : "Weather unavailable"
            }
            isLoadingIranWeather = false

        case .canada:
            let city = selectedCanadaCity
            isLoadingCanadaWeather = true
            canadaWeatherError = nil
            let info = await WeatherService.fetchWeather(for: city)
            guard selectedCanadaCityID == city.id else {
                isLoadingCanadaWeather = false
                return
            }
            if let info = info {
                canadaWeather = info
                lastWeatherUpdate = Date()
            } else {
                canadaWeatherError = killSwitchActive ? "Blocked by Kill Switch" : "Weather unavailable"
            }
            isLoadingCanadaWeather = false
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
                sendNotification(
                    title: L10n.t("Public IP Changed", "تغییر IP عمومی", language),
                    body: "\(prev) → \(info.ip) (\(info.locationSummary))"
                )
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
            if autoQuitAppsEnabled {
                triggerAutoQuitAppsNow()
            }
            sendNotification(
                title: L10n.t("VPN Dropped — Kill Switch Triggered", "قطع VPN — فعال‌سازی Kill Switch", language),
                body: L10n.t("Outbound network traffic is being blocked automatically.", "ترافیک خروجی به‌صورت خودکار مسدود شد.", language)
            )
            await setKillSwitch(enabled: true)
            return
        }

        let expectedIP = trustedPublicIP.trimmingCharacters(in: .whitespacesAndNewlines)
        if !expectedIP.isEmpty, let currentIP = publicIPInfo?.ip, currentIP != expectedIP {
            addLog(.alert, category: "Kill Switch", message: "Public IP (\(currentIP)) does not match trusted IP (\(expectedIP)). Auto-triggering Kill Switch.")
            sendNotification(
                title: L10n.t("IP Leak Detected — Kill Switch Triggered", "نشت IP شناسایی شد — فعال‌سازی Kill Switch", language),
                body: "\(currentIP) ≠ \(expectedIP)"
            )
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
                if conn.threatLevel == .critical {
                    sendNotification(
                        title: L10n.t("Critical Outbound Threat", "تهدید بحرانی شبکه", language),
                        body: "\(conn.processName) → \(conn.remoteIP):\(conn.remotePort) (\(topReason))"
                    )
                }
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
            blockedIPs: blockedIPs,
            blockIPv6: blockIPv6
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
            blockedIPs: blockedIPs,
            blockIPv6: blockIPv6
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
