import Foundation
import Network
import AppKit
import Combine

@MainActor
final class AppCoordinator: ObservableObject {
    @Published var snapshot: NetworkSnapshot = NetworkSnapshot()
    @Published var baselineSnapshot: NetworkSnapshot?
    @Published var protectionState: ProtectionState = .disarmed
    @Published var settings: AppSettings = AppSettings() {
        didSet {
            saveSettings()
            AppDelegate.sharedHideDockWhenClosed = settings.hideDockWhenClosed
            if oldValue.showDesktopWidget != settings.showDesktopWidget ||
               oldValue.widgetLayerMode != settings.widgetLayerMode {
                widgetController.syncWithSettings()
            }
            if oldValue.checkIntervalSeconds != settings.checkIntervalSeconds {
                restartPollingTimer()
            }
        }
    }
    @Published var archive: [IPArchiveEntry] = []
    @Published var lastTriggerReason: String?
    @Published var lastActionsTaken: [String] = []
    @Published var lastError: String?
    @Published var isCheckingNow: Bool = false
    @Published var isPasswordlessFirewallReady: Bool = false
    @Published var firewallCurrentlyBlocked: Bool = false
    @Published var strictVPNOnlyActive: Bool = false
    @Published var wifiCurrentlyTurnedOff: Bool = false
    @Published var launchAtLoginEnabled: Bool = false
    @Published var isSettingsUnlocked: Bool = false
    @Published var traffic: TrafficSnapshot = TrafficSnapshot()
    @Published var speedHistory: [SpeedSample] = []
    @Published var sitePingResults: [UUID: SitePingResult] = [:]
    @Published var isCheckingSites: Bool = false
    @Published var dnsLeakReport: DNSLeakReport = DNSLeakReport()
    @Published var isTestingDNSLeak: Bool = false

    var dataFolderPath: String { appSupportURL.path }

    private let inspector = NetworkInspector()
    private let engine = KillSwitchEngine()
    private let launchAgent = LaunchAgentManager()
    private let widgetController = DesktopWidgetController()
    private let trafficMonitor = TrafficMonitor()
    private let sitePingMonitor = SitePingMonitor()
    private let dnsLeakTester = DNSLeakTester()
    private var sitePingTask: Task<Void, Never>?
    private var dnsLeakTask: Task<Void, Never>?
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.ipkillswitch.pathmonitor", qos: .userInitiated)
    private var pollingTask: Task<Void, Never>?
    private var trafficTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var currentWiFiDevice: String = "en0"
    private var hasRecordedInitial = false
    private var didAutoArm = false

    private let appSupportURL: URL
    private let settingsURL: URL
    private let archiveURL: URL

    var l10n: L10n { L10n(lang: settings.language) }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.appSupportURL = base.appendingPathComponent("IPKillSwitch", isDirectory: true)
        self.settingsURL = appSupportURL.appendingPathComponent("settings.json")
        self.archiveURL = appSupportURL.appendingPathComponent("ip_archive.json")

        try? FileManager.default.createDirectory(at: appSupportURL, withIntermediateDirectories: true)

        loadSettings()
        loadArchive()
        refreshFirewallPrivilegeStatus()
        launchAtLoginEnabled = launchAgent.isEnabled()
        AppDelegate.sharedHideDockWhenClosed = settings.hideDockWhenClosed
        engine.requestNotificationPermission()

        currentWiFiDevice = inspector.detectWiFiDevice()
        startMonitoring()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.widgetController.attach(to: self)
        }
    }

    func updateWidgetPosition(x: Double, y: Double) {
        if settings.widgetPosX != x || settings.widgetPosY != y {
            settings.widgetPosX = x
            settings.widgetPosY = y
        }
    }

    deinit {
        pathMonitor.cancel()
        pollingTask?.cancel()
        trafficTask?.cancel()
        sitePingTask?.cancel()
        dnsLeakTask?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    // MARK: - Monitoring

    private func startMonitoring() {
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.performCheck(isManual: false, triggeredByPathChange: true)
            }
        }
        pathMonitor.start(queue: monitorQueue)

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.performCheck(isManual: false, triggeredByPathChange: true)
            }
        }

        restartPollingTimer()
        startTrafficMonitorLoop()

        Task {
            await performCheck(isManual: false, triggeredByPathChange: false)
            if settings.autoArmOnLaunch && !didAutoArm && protectionState == .disarmed {
                didAutoArm = true
                armProtection()
            }
        }
    }

    private func startTrafficMonitorLoop() {
        trafficTask?.cancel()
        trafficTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let snap = await Task.detached(priority: .utility) { [monitor = self.trafficMonitor] in
                    monitor.sample()
                }.value
                if Task.isCancelled { break }
                self.traffic = snap
                if snap.errorMessage == nil {
                    self.speedHistory.append(SpeedSample(
                        timestamp: snap.timestamp,
                        downloadRate: snap.totalRateIn,
                        uploadRate: snap.totalRateOut
                    ))
                    if self.speedHistory.count > 60 {
                        self.speedHistory.removeFirst(self.speedHistory.count - 60)
                    }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func resetTrafficCounters() {
        trafficMonitor.resetSessionBaseline()
        speedHistory.removeAll()
    }

    private func restartPollingTimer() {
        pollingTask?.cancel()
        let interval = max(2.0, settings.checkIntervalSeconds)
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                if Task.isCancelled { break }
                await self?.performCheck(isManual: false, triggeredByPathChange: false)
            }
        }
    }

    func manualRefresh() {
        Task {
            await performCheck(isManual: true, triggeredByPathChange: false)
        }
    }

    func performCheck(isManual: Bool, triggeredByPathChange: Bool) async {
        // Don't spam checks while blocked; still update local info if manual
        if protectionState == .triggered && !isManual {
            return
        }

        isCheckingNow = true
        defer { isCheckingNow = false }

        let localInfo = await Task.detached(priority: .userInitiated) { [inspector] in
            inspector.inspectLocalNetwork()
        }.value

        currentWiFiDevice = localInfo.wifiDevice
        let previousSnapshot = snapshot

        // Update local fields immediately
        snapshot.localIP = localInfo.localIP
        snapshot.gatewayIP = localInfo.gatewayIP
        snapshot.dnsServers = localInfo.dnsServers
        snapshot.interfaceName = localInfo.interfaceName
        snapshot.wifiSSID = localInfo.wifiSSID
        snapshot.vpnActive = localInfo.vpnActive
        snapshot.vpnInterfaces = localInfo.vpnInterfaces
        snapshot.timestamp = Date()

        // 1. Instant local/Wi-Fi/VPN trigger evaluation BEFORE waiting for HTTP
        if protectionState == .armed, let baseline = baselineSnapshot {
            if let instantReason = evaluateLocalTriggers(baseline: baseline, current: localInfo) {
                executeKillSwitch(reason: instantReason.reason, eventType: instantReason.eventType, previousPublicIP: previousSnapshot.publicIP)
                return
            }
        }

        // 2. Fetch Public IP
        let fetchedPublicIP = await inspector.fetchPublicIP()
        if let newIP = fetchedPublicIP {
            let oldIP = snapshot.publicIP
            snapshot.publicIP = newIP

            // Fetch Geo/ISP asynchronously without blocking kill switch
            if newIP != oldIP || snapshot.isp.isEmpty {
                Task { [weak self] in
                    guard let self else { return }
                    if let geo = await self.inspector.fetchGeoInfo(for: newIP) {
                        if self.snapshot.publicIP == newIP {
                            self.snapshot.isp = geo.isp
                            self.snapshot.country = geo.country
                            self.snapshot.countryCode = geo.countryCode
                            self.snapshot.city = geo.city
                        }
                        self.enrichLatestArchiveEntry(for: newIP, geo: geo)
                    }
                }
            }

            // 3. Evaluate Public IP trigger if armed
            if protectionState == .armed, let baseline = baselineSnapshot {
                if settings.triggerOnPublicIPChange,
                   baseline.publicIP != "—",
                   newIP != baseline.publicIP,
                   !settings.trustedPublicIPs.contains(newIP) {
                    let reason = l10n.t(
                        "تغییر IP عمومی از \(baseline.publicIP) به \(newIP)",
                        "Public IP changed from \(baseline.publicIP) to \(newIP)"
                    )
                    executeKillSwitch(reason: reason, eventType: .publicIPChanged, previousPublicIP: baseline.publicIP)
                    return
                }
            }

            // 4. Archive logging for normal observations
            if !hasRecordedInitial {
                hasRecordedInitial = true
                appendArchive(eventType: .initial, previousPublicIP: nil, triggered: false, actions: [], note: nil)
            } else if isManual {
                appendArchive(eventType: .manualCheck, previousPublicIP: oldIP == newIP ? nil : oldIP, triggered: false, actions: [], note: nil)
            } else if oldIP != "—" && oldIP != newIP {
                appendArchive(eventType: .publicIPChanged, previousPublicIP: oldIP, triggered: false, actions: [], note: nil)
                if settings.autoCheckSitesOnIPChange && !firewallCurrentlyBlocked {
                    checkAllSites()
                }
                if settings.autoCheckDNSLeakOnIPChange && !firewallCurrentlyBlocked {
                    runDNSLeakTest()
                }
            } else if previousSnapshot.wifiSSID != "—" && previousSnapshot.wifiSSID != localInfo.wifiSSID {
                appendArchive(eventType: .wifiChanged, previousPublicIP: nil, triggered: false, actions: [], note: "\(previousSnapshot.wifiSSID) → \(localInfo.wifiSSID)")
            } else if previousSnapshot.gatewayIP != "—" && localInfo.gatewayIP != "—" && previousSnapshot.gatewayIP != localInfo.gatewayIP {
                appendArchive(eventType: .gatewayChanged, previousPublicIP: nil, triggered: false, actions: [], note: "Gateway: \(previousSnapshot.gatewayIP) → \(localInfo.gatewayIP)")
            } else if !previousSnapshot.dnsServers.isEmpty && !localInfo.dnsServers.isEmpty && Set(previousSnapshot.dnsServers) != Set(localInfo.dnsServers) {
                appendArchive(eventType: .dnsChanged, previousPublicIP: nil, triggered: false, actions: [], note: "DNS: \(previousSnapshot.dnsSummary) → \(localInfo.dnsServers.prefix(3).joined(separator: ", "))")
            } else if previousSnapshot.localIP != "—" && previousSnapshot.localIP != localInfo.localIP {
                appendArchive(eventType: .localIPChanged, previousPublicIP: nil, triggered: false, actions: [], note: "\(previousSnapshot.localIP) → \(localInfo.localIP)")
            } else if triggeredByPathChange && previousSnapshot.vpnActive && !localInfo.vpnActive {
                appendArchive(eventType: .vpnDropped, previousPublicIP: nil, triggered: false, actions: [], note: nil)
            }
        } else if !hasRecordedInitial && localInfo.localIP != "—" {
            hasRecordedInitial = true
            appendArchive(eventType: .initial, previousPublicIP: nil, triggered: false, actions: [], note: "Offline / No Public IP")
        }
    }

    private func evaluateLocalTriggers(baseline: NetworkSnapshot, current: LocalNetworkInfo) -> (reason: String, eventType: IPEventType)? {
        if settings.triggerOnWiFiChange,
           baseline.wifiSSID != "—",
           current.wifiSSID != baseline.wifiSSID,
           current.wifiSSID != "Wi-Fi Off",
           !settings.trustedWiFiSSIDs.contains(current.wifiSSID) {
            let reason = l10n.t(
                "تغییر شبکه Wi-Fi از «\(baseline.wifiSSID)» به «\(current.wifiSSID)»",
                "Wi-Fi changed from '\(baseline.wifiSSID)' to '\(current.wifiSSID)'"
            )
            return (reason, .wifiChanged)
        }

        if settings.triggerOnLocalIPChange,
           baseline.localIP != "—",
           current.localIP != "—",
           current.localIP != baseline.localIP {
            // If new Wi-Fi is explicitly trusted, allow its local IP unless public IP changes
            if !settings.trustedWiFiSSIDs.contains(current.wifiSSID) {
                let reason = l10n.t(
                    "تغییر IP داخلی از \(baseline.localIP) به \(current.localIP)",
                    "Local IP changed from \(baseline.localIP) to \(current.localIP)"
                )
                return (reason, .localIPChanged)
            }
        }

        if settings.triggerOnGatewayChange,
           baseline.gatewayIP != "—",
           current.gatewayIP != "—",
           current.gatewayIP != baseline.gatewayIP,
           !settings.trustedWiFiSSIDs.contains(current.wifiSSID) {
            let reason = l10n.t(
                "تغییر روتر / Gateway از \(baseline.gatewayIP) به \(current.gatewayIP)",
                "Gateway changed from \(baseline.gatewayIP) to \(current.gatewayIP)"
            )
            return (reason, .gatewayChanged)
        }

        if settings.triggerOnDNSChange,
           !baseline.dnsServers.isEmpty,
           !current.dnsServers.isEmpty,
           Set(current.dnsServers) != Set(baseline.dnsServers),
           !settings.trustedWiFiSSIDs.contains(current.wifiSSID) {
            let oldDNS = baseline.dnsServers.prefix(2).joined(separator: ", ")
            let newDNS = current.dnsServers.prefix(2).joined(separator: ", ")
            let reason = l10n.t(
                "نشت یا تغییر DNS از [\(oldDNS)] به [\(newDNS)]",
                "DNS changed/leaked from [\(oldDNS)] to [\(newDNS)]"
            )
            return (reason, .dnsChanged)
        }

        if settings.triggerOnVPNDrop,
           baseline.vpnActive && !current.vpnActive {
            let reason = l10n.t(
                "اتصال VPN قطع شد (\(baseline.vpnInterfaces.joined(separator: ", ")))",
                "VPN connection dropped (\(baseline.vpnInterfaces.joined(separator: ", ")))"
            )
            return (reason, .vpnDropped)
        }

        return nil
    }

    // MARK: - Arm / Disarm / Kill Switch

    func armProtection() {
        lastError = nil
        lastTriggerReason = nil
        lastActionsTaken = []
        baselineSnapshot = snapshot
        protectionState = .armed

        if settings.strictVPNOnlyMode {
            let vpnIfaces = snapshot.vpnInterfaces
            let currentSettings = settings
            if vpnIfaces.isEmpty {
                lastError = l10n.t(
                    "حالت سخت‌گیرانه VPN-Only فعال است ولی تونل VPN پیدا نشد؛ محافظت عادی فعال شد.",
                    "Strict VPN-Only is enabled but no active VPN tunnel was detected; standard protection armed."
                )
            } else {
                Task.detached(priority: .userInitiated) { [engine] in
                    let res = engine.enableStrictVPNOnlyFirewall(vpnInterfaces: vpnIfaces, settings: currentSettings)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        if res.success {
                            self.strictVPNOnlyActive = true
                            self.firewallCurrentlyBlocked = true
                            self.lastActionsTaken = [res.message]
                        } else {
                            self.lastError = res.message
                        }
                    }
                }
            }
        }
    }

    func disarmProtection() {
        if protectionState == .triggered {
            restoreNetworkAndDisarm()
            return
        }
        if settings.requireTouchIDToUnlock {
            let reason = l10n.t("برای غیرفعال کردن محافظت IP Kill Switch احراز هویت کنید", "Authenticate to disarm IP Kill Switch")
            Task {
                let auth = await BiometricAuth.authenticate(reason: reason)
                if auth.success {
                    self.performDisarmNow()
                } else if let err = auth.error {
                    self.lastError = err
                }
            }
        } else {
            performDisarmNow()
        }
    }

    private func performDisarmNow() {
        let shouldUnblockPF = strictVPNOnlyActive || firewallCurrentlyBlocked
        protectionState = .disarmed
        baselineSnapshot = nil
        lastTriggerReason = nil
        lastError = nil
        strictVPNOnlyActive = false

        if shouldUnblockPF {
            Task.detached(priority: .userInitiated) { [engine] in
                _ = engine.unblockFirewall()
                await MainActor.run { [weak self] in
                    self?.firewallCurrentlyBlocked = false
                }
            }
        }
    }

    func toggleArm() {
        switch protectionState {
        case .disarmed:
            armProtection()
        case .armed:
            disarmProtection()
        case .triggered:
            restoreNetworkAndDisarm()
        }
    }

    func unlockSettingsWithTouchID() {
        let reason = l10n.t("برای تغییر تنظیمات IP Kill Switch احراز هویت کنید", "Authenticate to unlock IP Kill Switch settings")
        Task {
            let auth = await BiometricAuth.authenticate(reason: reason)
            if auth.success {
                self.isSettingsUnlocked = true
                self.lastError = nil
            } else if let err = auth.error {
                self.lastError = err
            }
        }
    }

    func lockSettings() {
        isSettingsUnlocked = false
    }

    func triggerManualKillSwitch() {
        let reason = l10n.t("تست دستی کیل سوییچ", "Manual Kill Switch Test")
        executeKillSwitch(reason: reason, eventType: .killSwitchTriggered, previousPublicIP: snapshot.publicIP)
    }

    private func executeKillSwitch(reason: String, eventType: IPEventType, previousPublicIP: String?) {
        protectionState = .triggered
        lastTriggerReason = reason
        lastError = nil

        let currentSettings = settings
        let device = currentWiFiDevice

        Task.detached(priority: .userInitiated) { [engine] in
            let result = engine.executeKillSwitch(settings: currentSettings, wifiDevice: device, reason: reason)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.lastActionsTaken = result.actionsTaken
                self.firewallCurrentlyBlocked = result.firewallBlocked
                self.wifiCurrentlyTurnedOff = result.wifiTurnedOff
                if !result.errors.isEmpty {
                    self.lastError = result.errors.joined(separator: " | ")
                }
                self.appendArchive(
                    eventType: eventType,
                    previousPublicIP: previousPublicIP,
                    triggered: true,
                    actions: result.actionsTaken,
                    note: reason
                )
            }
        }
    }

    func restoreNetworkAndDisarm() {
        if settings.requireTouchIDToUnlock {
            let reason = l10n.t("برای بازگردانی اینترنت و باز کردن قفل کیل سوییچ احراز هویت کنید", "Authenticate to restore internet and unlock Kill Switch")
            Task {
                let auth = await BiometricAuth.authenticate(reason: reason)
                if auth.success {
                    self.performRestoreNow()
                } else if let err = auth.error {
                    self.lastError = err
                }
            }
        } else {
            performRestoreNow()
        }
    }

    private func performRestoreNow() {
        let device = currentWiFiDevice
        let shouldRestorePF = firewallCurrentlyBlocked || strictVPNOnlyActive || settings.actionBlockFirewall
        let shouldRestoreWiFi = wifiCurrentlyTurnedOff || settings.actionTurnOffWiFi

        Task.detached(priority: .userInitiated) { [engine] in
            let res = engine.restoreNetwork(
                wifiDevice: device,
                restoreFirewall: shouldRestorePF,
                restoreWiFi: shouldRestoreWiFi
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.firewallCurrentlyBlocked = false
                self.strictVPNOnlyActive = false
                self.wifiCurrentlyTurnedOff = false
                self.protectionState = .disarmed
                self.baselineSnapshot = nil
                self.lastTriggerReason = nil
                self.lastActionsTaken = res.actions
                self.lastError = res.errors.isEmpty ? nil : res.errors.joined(separator: " | ")

                self.appendArchive(
                    eventType: .restored,
                    previousPublicIP: nil,
                    triggered: false,
                    actions: res.actions,
                    note: self.l10n.t("بازگردانی دستی شبکه", "Manual network restore")
                )

                // Re-check network after Wi-Fi comes back up
                Task {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    await self.performCheck(isManual: false, triggeredByPathChange: false)
                }
            }
        }
    }

    // MARK: - Firewall Privilege Helper

    func refreshFirewallPrivilegeStatus() {
        Task.detached { [engine] in
            let ready = engine.isPasswordlessFirewallConfigured()
            await MainActor.run { [weak self] in
                self?.isPasswordlessFirewallReady = ready
            }
        }
    }

    func setupPasswordlessFirewall() {
        Task.detached { [engine] in
            let res = engine.installPasswordlessFirewallRule()
            let ready = engine.isPasswordlessFirewallConfigured()
            await MainActor.run { [weak self] in
                self?.isPasswordlessFirewallReady = ready
                if !res.success {
                    self?.lastError = res.message
                } else {
                    self?.lastError = nil
                }
            }
        }
    }

    func removePasswordlessFirewall() {
        Task.detached { [engine] in
            _ = engine.removePasswordlessFirewallRule()
            let ready = engine.isPasswordlessFirewallConfigured()
            await MainActor.run { [weak self] in
                self?.isPasswordlessFirewallReady = ready
            }
        }
    }

    // MARK: - Launch at Login (Always-On)

    func setLaunchAtLogin(_ enabled: Bool) {
        let res = enabled ? launchAgent.enable() : launchAgent.disable()
        launchAtLoginEnabled = launchAgent.isEnabled()
        if !res.success, let err = res.error {
            lastError = err
        } else {
            lastError = nil
        }
    }

    // MARK: - Whitelist & Target Apps Helpers

    func addTrustedIP(_ ip: String) {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "—", !settings.trustedPublicIPs.contains(trimmed) else { return }
        settings.trustedPublicIPs.append(trimmed)
    }

    func removeTrustedIP(_ ip: String) {
        settings.trustedPublicIPs.removeAll { $0 == ip }
    }

    func addTrustedWiFi(_ ssid: String) {
        let trimmed = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "—", !settings.trustedWiFiSSIDs.contains(trimmed) else { return }
        settings.trustedWiFiSSIDs.append(trimmed)
    }

    func removeTrustedWiFi(_ ssid: String) {
        settings.trustedWiFiSSIDs.removeAll { $0 == ssid }
    }

    func addTargetApp(_ app: KillTargetApp) {
        guard !settings.targetApps.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) else { return }
        settings.targetApps.append(app)
    }

    func removeTargetApp(_ app: KillTargetApp) {
        settings.targetApps.removeAll { $0.bundleIdentifier == app.bundleIdentifier }
    }

    func runningUserApps() -> [KillTargetApp] {
        let myBundleID = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != myBundleID }
            .compactMap { app -> KillTargetApp? in
                guard let bid = app.bundleIdentifier, let name = app.localizedName else { return nil }
                return KillTargetApp(name: name, bundleIdentifier: bid)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Archive Management

    private func appendArchive(eventType: IPEventType, previousPublicIP: String?, triggered: Bool, actions: [String], note: String?) {
        let entry = IPArchiveEntry(
            timestamp: Date(),
            publicIP: snapshot.publicIP,
            previousPublicIP: previousPublicIP,
            localIP: snapshot.localIP,
            gatewayIP: snapshot.gatewayIP == "—" ? nil : snapshot.gatewayIP,
            dnsServers: snapshot.dnsServers.isEmpty ? nil : snapshot.dnsServers,
            wifiSSID: snapshot.wifiSSID,
            interfaceName: snapshot.interfaceName,
            vpnActive: snapshot.vpnActive,
            isp: snapshot.isp.isEmpty ? nil : snapshot.isp,
            location: snapshot.locationSummary.isEmpty ? nil : snapshot.locationSummary,
            countryCode: snapshot.countryCode.isEmpty ? nil : snapshot.countryCode,
            eventType: eventType,
            killSwitchTriggered: triggered,
            actionsTaken: actions,
            note: note
        )
        archive.insert(entry, at: 0)
        if archive.count > 5000 {
            archive = Array(archive.prefix(5000))
        }
        saveArchive()
    }

    private func enrichLatestArchiveEntry(for ip: String, geo: GeoIPInfo) {
        let loc = [geo.city, geo.country].filter { !$0.isEmpty }.joined(separator: ", ")
        var changed = false
        for idx in archive.indices.prefix(5) {
            if archive[idx].publicIP == ip && (archive[idx].isp == nil || archive[idx].location == nil || archive[idx].countryCode == nil) {
                if !geo.isp.isEmpty { archive[idx].isp = geo.isp }
                if !loc.isEmpty { archive[idx].location = loc }
                if !geo.countryCode.isEmpty { archive[idx].countryCode = geo.countryCode }
                changed = true
            }
        }
        if changed {
            saveArchive()
        }
    }

    func clearArchive() {
        archive.removeAll()
        saveArchive()
    }

    func exportArchiveCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ip-killswitch-archive.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let iso = ISO8601DateFormatter()
        var lines = ["Timestamp,Event,PublicIP,PreviousPublicIP,LocalIP,GatewayIP,DNS,WiFiSSID,Interface,VPN,ISP,Location,Triggered,Actions,Note"]
        for item in archive {
            let fields: [String] = [
                iso.string(from: item.timestamp),
                item.eventType.rawValue,
                item.publicIP,
                item.previousPublicIP ?? "",
                item.localIP,
                item.gatewayIP ?? "",
                (item.dnsServers ?? []).joined(separator: "; "),
                item.wifiSSID,
                item.interfaceName,
                item.vpnActive ? "Yes" : "No",
                item.isp ?? "",
                item.location ?? "",
                item.killSwitchTriggered ? "Yes" : "No",
                item.actionsTaken.joined(separator: "; "),
                item.note ?? ""
            ].map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }
            lines.append(fields.joined(separator: ","))
        }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    func exportArchiveJSON() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ip-killswitch-archive.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(archive) {
            try? data.write(to: url)
        }
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: - Settings Backup & Restore

    func openDataFolderInFinder() {
        NSWorkspace.shared.open(appSupportURL)
    }

    func exportSettingsBackup() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ipkillswitch-settings-backup.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(settings) {
            try? data.write(to: url)
        }
    }

    func importSettingsBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
            settings = decoded
            lastError = nil
        } catch {
            lastError = l10n.t("فایل بکاپ معتبر نیست: \(error.localizedDescription)", "Invalid backup file: \(error.localizedDescription)")
        }
    }

    // MARK: - Site Reachability / Ping

    func checkAllSites() {
        sitePingTask?.cancel()
        let sites = settings.pingSites
        let ip = snapshot.publicIP
        isCheckingSites = true
        for site in sites {
            sitePingResults[site.id] = SitePingResult(id: site.id, status: .checking, checkedAt: nil, checkedWithIP: ip)
        }

        sitePingTask = Task { [weak self] in
            guard let self else { return }
            let monitor = self.sitePingMonitor
            await withTaskGroup(of: SitePingResult.self) { group in
                for site in sites {
                    group.addTask {
                        await monitor.checkSite(site, currentIP: ip)
                    }
                }
                for await result in group {
                    if Task.isCancelled { break }
                    self.sitePingResults[result.id] = result
                }
            }
            if !Task.isCancelled {
                self.isCheckingSites = false
            }
        }
    }

    func checkSingleSite(_ site: PingSiteTarget) {
        let ip = snapshot.publicIP
        sitePingResults[site.id] = SitePingResult(id: site.id, status: .checking, checkedAt: nil, checkedWithIP: ip)
        Task { [weak self] in
            guard let self else { return }
            let res = await self.sitePingMonitor.checkSite(site, currentIP: ip)
            self.sitePingResults[res.id] = res
        }
    }

    func addPingSite(name: String, urlString: String, category: SiteCategory) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = (trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://"))
            ? trimmed
            : "https://\(trimmed)"
        let target = PingSiteTarget(name: name, urlString: normalized, category: category)
        settings.pingSites.append(target)
        checkSingleSite(target)
    }

    func removePingSite(_ site: PingSiteTarget) {
        settings.pingSites.removeAll { $0.id == site.id }
        sitePingResults.removeValue(forKey: site.id)
    }

    func resetDefaultPingSites() {
        settings.pingSites = PingSiteTarget.defaults
        sitePingResults.removeAll()
        checkAllSites()
    }

    // MARK: - External DNS Leak Test

    func runDNSLeakTest() {
        dnsLeakTask?.cancel()
        isTestingDNSLeak = true
        dnsLeakReport.verdict = .testing
        let ip = snapshot.publicIP
        let cc = snapshot.countryCode

        dnsLeakTask = Task { [weak self] in
            guard let self else { return }
            let report = await self.dnsLeakTester.runTest(currentPublicIP: ip, currentCountryCode: cc)
            if Task.isCancelled { return }
            self.dnsLeakReport = report
            self.isTestingDNSLeak = false

            if report.verdict == .leaking && self.protectionState == .armed && self.settings.triggerOnExternalDNSLeak {
                let reason = self.l10n.t(
                    "نشتی واقعی DNS شناسایی شد: \(report.summaryFA)",
                    "External DNS Leak Detected: \(report.summaryEN)"
                )
                self.executeKillSwitch(reason: reason, eventType: .dnsChanged, previousPublicIP: nil)
            }
        }
    }

    // MARK: - Persistence

    private func loadSettings() {
        guard let data = try? Data(contentsOf: settingsURL),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else { return }
        settings = decoded
    }

    private func saveSettings() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(settings) {
            try? data.write(to: settingsURL)
        }
    }

    private func loadArchive() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: archiveURL),
              let decoded = try? decoder.decode([IPArchiveEntry].self, from: data) else { return }
        archive = decoded
    }

    private func saveArchive() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(archive) {
            try? data.write(to: archiveURL)
        }
    }
}
