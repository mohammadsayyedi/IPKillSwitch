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
            if oldValue.pingStabilityHost != settings.pingStabilityHost {
                resetPingStabilityStats()
            }
            if oldValue.panicHotkeyEnabled != settings.panicHotkeyEnabled {
                configurePanicHotkey()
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
    @Published var pingStabilityHistory: [PingStabilitySample] = []
    @Published var pingStabilityStats: PingStabilityStats = .empty
    @Published var sitePingResults: [UUID: SitePingResult] = [:]
    @Published var isCheckingSites: Bool = false
    @Published var dnsLeakReport: DNSLeakReport = DNSLeakReport()
    @Published var isTestingDNSLeak: Bool = false
    @Published var leakAuditReport: LeakAuditReport = LeakAuditReport()
    @Published var updateState: UpdateCheckState = .idle
    @Published var activeIPChangeBanner: IPChangeBanner? = nil
    @Published var lastKilledAppURLs: [URL] = []

    let threatMonitor = ThreatMonitorController()
    let serviceBlocker = ServiceBlockerController()
    let systemTelemetry = SystemTelemetryController()
    let activityTrace = ActivityTraceController()
    let securityV3 = SecuritySuiteV3Controller()
    let worldStatus = WorldStatusController()
    @Published var requestedActivityPID: Int32? = nil

    var dataFolderPath: String { appSupportURL.path }

    private let inspector = NetworkInspector()
    private let engine = KillSwitchEngine()
    private let launchAgent = LaunchAgentManager()
    private let widgetController = DesktopWidgetController()
    private let trafficMonitor = TrafficMonitor()
    private let pingStabilityMonitor = PingStabilityMonitor()
    private let sitePingMonitor = SitePingMonitor()
    private let dnsLeakTester = DNSLeakTester()
    private let leakAuditChecker = LeakAuditChecker()
    private let updateChecker = UpdateChecker()
    private var sitePingTask: Task<Void, Never>?
    private var dnsLeakTask: Task<Void, Never>?
    private var leakAuditTask: Task<Void, Never>?
    private var pingStabilityTask: Task<Void, Never>?
    private var pingTotalProbes: Int = 0
    private var pingLostProbes: Int = 0
    private let pathMonitor = NWPathMonitor()
    private let fastWatcher = FastNetworkEventWatcher()
    private let monitorQueue = DispatchQueue(label: "com.ipkillswitch.pathmonitor", qos: .userInitiated)
    private var pollingTask: Task<Void, Never>?
    private var fastWatchTask: Task<Void, Never>?
    private var trafficTask: Task<Void, Never>?
    private var ipFeedUpdateTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var backgroundActivity: NSObjectProtocol?
    private var isFastChecking = false
    private var pendingFastRecheck = false
    private var currentWiFiDevice: String = "en0"
    private var hasRecordedInitial = false
    private var didAutoArm = false
    private var pendingAutoArmOnVPNReconnect = false
    private var vpnConnectGraceUntil: Date? = nil
    private static let vpnConnectGraceDuration: TimeInterval = 5.0

    private var isInVPNConnectGracePeriod: Bool {
        guard let until = vpnConnectGraceUntil else { return false }
        return Date() < until
    }

    private func beginVPNConnectStabilizationWindow(seconds: TimeInterval = AppCoordinator.vpnConnectGraceDuration) {
        vpnConnectGraceUntil = Date().addingTimeInterval(seconds)
    }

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
        configurePanicHotkey()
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

    func configurePanicHotkey() {
        if settings.panicHotkeyEnabled {
            GlobalHotkeyManager.shared.register { [weak self] in
                guard let self else { return }
                NSSound.beep()
                if self.protectionState == .triggered {
                    self.restoreNetworkAndDisarm()
                } else {
                    self.triggerManualKillSwitch()
                }
            }
        } else {
            GlobalHotkeyManager.shared.unregister()
        }
    }

    deinit {
        pathMonitor.cancel()
        fastWatcher.stop()
        pollingTask?.cancel()
        fastWatchTask?.cancel()
        trafficTask?.cancel()
        ipFeedUpdateTask?.cancel()
        pingStabilityTask?.cancel()
        sitePingTask?.cancel()
        dnsLeakTask?.cancel()
        leakAuditTask?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let backgroundActivity {
            ProcessInfo.processInfo.endActivity(backgroundActivity)
        }
    }

    // MARK: - Monitoring

    private func startMonitoring() {
        // Prevent macOS App Nap from throttling sub-second VPN disconnect monitoring in background
        backgroundActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled],
            reason: "Sub-second VPN disconnect monitoring for IPKillSwitch"
        )

        // Real-time dual-layer watcher (SCDynamicStore + NWPathMonitor, 25ms debounce)
        fastWatcher.start { [weak self] in
            Task { @MainActor [weak self] in
                await self?.performFastVPNAndProxyCheck(triggerSource: "System network change")
                await self?.performCheck(isManual: false, triggeredByPathChange: true)
            }
        }

        // Sub-second (500ms) local-only watchdog while armed — zero HTTP, catches any silent route drop
        fastWatchTask?.cancel()
        fastWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { break }
                guard let self else { break }
                if self.protectionState == .armed {
                    await self.performFastVPNAndProxyCheck(triggerSource: "Sub-second watchdog")
                }
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.performFastVPNAndProxyCheck(triggerSource: "System wake")
                await self?.performCheck(isManual: false, triggeredByPathChange: true)
            }
        }

        restartPollingTimer()
        startTrafficMonitorLoop()
        startPingStabilityLoop()
        startCompanyIPFeedAutoUpdateLoop()

        Task {
            await performCheck(isManual: false, triggeredByPathChange: false)
            if settings.autoArmOnLaunch && !didAutoArm && protectionState == .disarmed {
                didAutoArm = true
                armProtection()
            }
            if settings.autoCheckUpdatesOnLaunch {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !Task.isCancelled {
                    checkForUpdates(userInitiated: false)
                }
            }
        }
    }

    private func startCompanyIPFeedAutoUpdateLoop() {
        ipFeedUpdateTask?.cancel()
        ipFeedUpdateTask = Task { [weak self] in
            // Short initial delay so app launch stays instantaneous
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            while !Task.isCancelled {
                guard let self else { break }
                if self.serviceBlocker.shouldAutoUpdateIPFeeds()
                    && !self.firewallCurrentlyBlocked
                    && !self.wifiCurrentlyTurnedOff {
                    _ = await self.serviceBlocker.refreshCompanyIPFeeds(
                        vpnInterfaces: self.snapshot.vpnInterfaces,
                        allowLAN: self.settings.allowLANInFirewall,
                        l10n: self.l10n,
                        autoApplyIfPasswordless: true,
                        isPasswordlessReady: self.isPasswordlessFirewallReady
                    )
                }
                // Check every 6 hours whether the 24-hour refresh interval has elapsed
                try? await Task.sleep(nanoseconds: 6 * 3600 * 1_000_000_000)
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
        resetPingStabilityStats()
    }

    private func startPingStabilityLoop() {
        pingStabilityTask?.cancel()
        pingStabilityTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                if !self.firewallCurrentlyBlocked && !self.wifiCurrentlyTurnedOff {
                    let host = self.settings.pingStabilityHost
                    let sample = await Task.detached(priority: .utility) { [monitor = self.pingStabilityMonitor] in
                        monitor.probe(host: host)
                    }.value
                    if Task.isCancelled { break }
                    self.pingTotalProbes += 1
                    if sample.isLost {
                        self.pingLostProbes += 1
                    }
                    self.pingStabilityHistory.append(sample)
                    if self.pingStabilityHistory.count > 120 {
                        self.pingStabilityHistory.removeFirst(self.pingStabilityHistory.count - 120)
                    }
                    self.pingStabilityStats = PingStabilityStats.compute(
                        samples: self.pingStabilityHistory,
                        totalProbes: self.pingTotalProbes,
                        lostProbes: self.pingLostProbes
                    )
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    func resetPingStabilityStats() {
        pingStabilityHistory.removeAll()
        pingTotalProbes = 0
        pingLostProbes = 0
        pingStabilityStats = .empty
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

    /// Ultra-fast (< 20ms) local-only VPN route & System Proxy check with zero HTTP or slow shell calls.
    /// Ensures sub-second Kill Switch activation on VPN disconnect, stale utun route loss, or proxy drop.
    func performFastVPNAndProxyCheck(triggerSource: String) async {
        guard protectionState == .armed, let baseline = baselineSnapshot else { return }

        if isFastChecking {
            pendingFastRecheck = true
            return
        }
        isFastChecking = true
        defer { isFastChecking = false }

        repeat {
            pendingFastRecheck = false
            guard protectionState == .armed else { return }

            let (routeSnapshot, proxyInfo) = await Task.detached(priority: .high) { [inspector] in
                let route = VPNRouteAnalyzer.captureFastSnapshot()
                let proxy = inspector.getSystemProxyInfo()
                return (route, proxy)
            }.value

            snapshot.vpnActive = routeSnapshot.hasActiveRoutedVPN
            snapshot.vpnInterfaces = routeSnapshot.vpnInterfaces
            snapshot.activeVPNInterface = routeSnapshot.activeRoutedVPNInterface
            snapshot.systemProxy = proxyInfo

            // If armed before VPN connected, promote baseline once an active VPN tunnel comes up
            let currentBaseline = baselineSnapshot ?? baseline
            let promotedBaseline = VPNRouteAnalyzer.promoteBaselineIfVPNConnected(
                baseline: currentBaseline,
                current: routeSnapshot
            )
            if !currentBaseline.vpnActive && promotedBaseline.vpnActive {
                baselineSnapshot = promotedBaseline
                beginVPNConnectStabilizationWindow()
            }

            let inGrace = isInVPNConnectGracePeriod
            if inGrace, let active = baselineSnapshot {
                var synced = VPNRouteAnalyzer.syncBaselineDuringStabilization(
                    baseline: active,
                    routeSnapshot: routeSnapshot
                )
                synced.systemProxy = proxyInfo
                baselineSnapshot = synced
            }

            let activeBaseline = baselineSnapshot ?? promotedBaseline
            if settings.triggerOnVPNDrop,
               VPNRouteAnalyzer.didVPNRouteDrop(
                   baselineVPNActive: activeBaseline.vpnActive,
                   baselineActiveVPNInterface: activeBaseline.activeVPNInterface,
                   current: routeSnapshot,
                   isWithinConnectGracePeriod: inGrace
               ) {
                let prevIface = activeBaseline.activeVPNInterface ?? activeBaseline.vpnInterfaces.joined(separator: ", ")
                let defRoute = routeSnapshot.defaultRouteInterface ?? "none"
                let reason = l10n.t(
                    "اتصال VPN قطع شد (\(prevIface) → مسیر فعلی: \(defRoute))",
                    "VPN connection dropped (\(prevIface) → default route: \(defRoute))"
                )
                executeKillSwitch(reason: reason, eventType: .vpnDropped, previousPublicIP: snapshot.publicIP)
                return
            }

            if !inGrace,
               settings.triggerOnSystemProxyChange,
               activeBaseline.systemProxy.signature != proxyInfo.signature {
                let reason = l10n.t(
                    "پروکسی سیستم تغییر کرد یا قطع شد (\(activeBaseline.systemProxy.summary) → \(proxyInfo.summary))",
                    "System Proxy changed/dropped (\(activeBaseline.systemProxy.summary) → \(proxyInfo.summary))"
                )
                executeKillSwitch(reason: reason, eventType: .proxyChanged, previousPublicIP: snapshot.publicIP)
                return
            }
        } while pendingFastRecheck
    }

    func performCheck(isManual: Bool, triggeredByPathChange: Bool) async {
        // When triggered, only evaluate Smart Auto-Restore if enabled (unless manual refresh)
        if protectionState == .triggered && !isManual {
            if settings.smartAutoRestore, let baseline = baselineSnapshot {
                let localInfo = await Task.detached(priority: .utility) { [inspector] in
                    inspector.inspectLocalNetwork()
                }.value
                snapshot.vpnActive = localInfo.vpnActive
                snapshot.vpnInterfaces = localInfo.vpnInterfaces
                snapshot.systemProxy = localInfo.systemProxy
                snapshot.wifiSSID = localInfo.wifiSSID
        if localInfo.wifiSSID != "—" && localInfo.wifiSSID != "Wi-Fi Off" {
            securityV3.handleSSIDChange(localInfo.wifiSSID, coordinator: self)
        }
                snapshot.localIP = localInfo.localIP

                let vpnRecovered = baseline.vpnActive && localInfo.vpnActive
                let proxyRecovered = baseline.systemProxy.isActive && localInfo.systemProxy.signature == baseline.systemProxy.signature
                var ipRecovered = false
                if !firewallCurrentlyBlocked && !wifiCurrentlyTurnedOff {
                    if let currentIP = await inspector.fetchPublicIP() {
                        ipRecovered = (currentIP == baseline.publicIP) || settings.trustedPublicIPs.contains(currentIP)
                    }
                }
                if vpnRecovered || proxyRecovered || ipRecovered {
                    performSmartAutoRestore()
                }
            }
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
        if localInfo.wifiSSID != "—" && localInfo.wifiSSID != "Wi-Fi Off" {
            securityV3.handleSSIDChange(localInfo.wifiSSID, coordinator: self)
        }
        snapshot.vpnActive = localInfo.vpnActive
        snapshot.vpnInterfaces = localInfo.vpnInterfaces
        snapshot.activeVPNInterface = localInfo.activeVPNInterface
        snapshot.systemProxy = localInfo.systemProxy
        snapshot.timestamp = Date()

        let localRouteSnapshot = VPNRouteSnapshot(
            vpnInterfaces: localInfo.vpnInterfaces,
            defaultRouteInterface: localInfo.activeVPNInterface ?? localInfo.interfaceName
        )

        // Auto-rearm protection once VPN reconnects after a manual network restore
        if VPNRouteAnalyzer.shouldAutoRearmOnVPNReconnect(
            protectionState: protectionState,
            pendingAutoArmOnVPNReconnect: pendingAutoArmOnVPNReconnect,
            current: localRouteSnapshot
        ) {
            armProtection(stabilizeForVPNConnect: true)
        }

        // If armed before VPN connected, promote baseline once an active VPN tunnel comes up
        if protectionState == .armed, let baseline = baselineSnapshot {
            let promoted = VPNRouteAnalyzer.promoteBaselineIfVPNConnected(
                baseline: baseline,
                current: localRouteSnapshot,
                localInfo: localInfo
            )
            if !baseline.vpnActive && promoted.vpnActive {
                baselineSnapshot = promoted
                beginVPNConnectStabilizationWindow()
            } else if isInVPNConnectGracePeriod {
                baselineSnapshot = VPNRouteAnalyzer.syncBaselineDuringStabilization(
                    baseline: baseline,
                    routeSnapshot: localRouteSnapshot,
                    localInfo: localInfo
                )
            }
        }

        // 1. Instant local/Wi-Fi/VPN trigger evaluation BEFORE waiting for HTTP
        // Suppressed during the brief VPN connect/reconnect stabilization window so handshake DNS/route updates don't flap
        if protectionState == .armed, !isInVPNConnectGracePeriod, let baseline = baselineSnapshot {
            if let instantReason = evaluateLocalTriggers(baseline: baseline, current: localInfo) {
                executeKillSwitch(reason: instantReason.reason, eventType: instantReason.eventType, previousPublicIP: previousSnapshot.publicIP)
                return
            }
        }

        // 2. Fetch Public IP
        let fetchedPublicIP = await inspector.fetchPublicIP()
        if let newIP = fetchedPublicIP {
            let oldIP = snapshot.publicIP
            let oldCountry = snapshot.country
            let oldCountryCode = snapshot.countryCode
            let ipDidChange = oldIP != "—" && oldIP != newIP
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
                            self.snapshot.reputation = geo.reputation
                        }
                        self.enrichLatestArchiveEntry(for: newIP, geo: geo)

                        // Enrich active monitor-only banner & alert if country changed
                        if var banner = self.activeIPChangeBanner, banner.newIP == newIP {
                            let prevCountryChanged = banner.countryChanged
                            banner.newCountry = geo.country
                            banner.newCountryCode = geo.countryCode
                            banner.isp = geo.isp
                            self.activeIPChangeBanner = banner

                            if banner.countryChanged && !prevCountryChanged && self.settings.monitorOnlyIPAlerts && self.protectionState != .triggered {
                                if self.settings.monitorOnlyPlaySound {
                                    NSSound(named: NSSound.Name("Sosumi"))?.play()
                                }
                                let title = self.l10n.t("⚠️ تغییر کشور و IP!", "⚠️ Country & IP Changed!")
                                let body = "\(banner.oldFlag) \(banner.oldCountry) (\(banner.oldIP)) → \(banner.newFlag) \(banner.newCountry) (\(banner.newIP))"
                                self.engine.sendNotification(title: title, body: body)
                            }
                        }
                    }
                }
            }

            // 3. Evaluate Public IP trigger if armed
            if protectionState == .armed, let baseline = baselineSnapshot {
                if baseline.publicIP == "—" || isInVPNConnectGracePeriod {
                    baselineSnapshot = VPNRouteAnalyzer.syncBaselineDuringStabilization(
                        baseline: baseline,
                        newPublicIP: newIP
                    )
                } else if settings.triggerOnPublicIPChange,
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
                if ipDidChange {
                    emitMonitorOnlyIPAlert(oldIP: oldIP, newIP: newIP, oldCountry: oldCountry, oldCountryCode: oldCountryCode)
                }
            } else if ipDidChange {
                appendArchive(eventType: .publicIPChanged, previousPublicIP: oldIP, triggered: false, actions: [], note: nil)
                emitMonitorOnlyIPAlert(oldIP: oldIP, newIP: newIP, oldCountry: oldCountry, oldCountryCode: oldCountryCode)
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
            } else if previousSnapshot.systemProxy.signature != localInfo.systemProxy.signature {
                appendArchive(eventType: .proxyChanged, previousPublicIP: nil, triggered: false, actions: [], note: "Proxy: \(previousSnapshot.systemProxy.summary) → \(localInfo.systemProxy.summary)")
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
           baseline.vpnActive {
            let routeLost = !current.vpnActive
                || (baseline.activeVPNInterface != nil && current.activeVPNInterface != baseline.activeVPNInterface)
            if routeLost {
                let prevIface = baseline.activeVPNInterface ?? baseline.vpnInterfaces.joined(separator: ", ")
                let reason = l10n.t(
                    "اتصال VPN قطع شد (\(prevIface) → مسیر فعلی: \(current.interfaceName))",
                    "VPN connection dropped (\(prevIface) → active interface: \(current.interfaceName))"
                )
                return (reason, .vpnDropped)
            }
        }

        if settings.triggerOnSystemProxyChange,
           baseline.systemProxy.signature != current.systemProxy.signature {
            let reason = l10n.t(
                "پروکسی سیستم تغییر کرد یا قطع شد (\(baseline.systemProxy.summary) → \(current.systemProxy.summary))",
                "System Proxy changed/dropped (\(baseline.systemProxy.summary) → \(current.systemProxy.summary))"
            )
            return (reason, .proxyChanged)
        }

        return nil
    }

    // MARK: - Arm / Disarm / Kill Switch

    func armProtection(stabilizeForVPNConnect: Bool = false) {
        lastError = nil
        lastTriggerReason = nil
        lastActionsTaken = []
        pendingAutoArmOnVPNReconnect = false
        var newBaseline = snapshot
        if stabilizeForVPNConnect {
            // Reset public IP so the newly connected VPN's IP is adopted on the next fetch instead of false-triggering
            newBaseline.publicIP = "—"
            beginVPNConnectStabilizationWindow()
        } else {
            vpnConnectGraceUntil = nil
        }
        baselineSnapshot = newBaseline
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
        pendingAutoArmOnVPNReconnect = false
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
                if !result.killedAppURLs.isEmpty {
                    self.lastKilledAppURLs = result.killedAppURLs
                }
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

    nonisolated static func shouldRelaunchKilledApps(relaunchSettingEnabled: Bool, isAutoRestore: Bool) -> Bool {
        relaunchSettingEnabled && !isAutoRestore
    }

    private func performRestoreNow(isAutoRestore: Bool = false) {
        let device = currentWiFiDevice
        let shouldRestorePF = firewallCurrentlyBlocked || strictVPNOnlyActive || settings.actionBlockFirewall
        let shouldRestoreWiFi = wifiCurrentlyTurnedOff || settings.actionTurnOffWiFi
        let appsToRelaunch = Self.shouldRelaunchKilledApps(
            relaunchSettingEnabled: settings.relaunchKilledAppsOnRestore,
            isAutoRestore: isAutoRestore
        ) ? lastKilledAppURLs : []

        Task.detached(priority: .userInitiated) { [engine] in
            let res = engine.restoreNetwork(
                wifiDevice: device,
                restoreFirewall: shouldRestorePF,
                restoreWiFi: shouldRestoreWiFi
            )
            var allActions = res.actions
            if !appsToRelaunch.isEmpty {
                let relaunched = await MainActor.run { engine.relaunchApps(appsToRelaunch) }
                if !relaunched.isEmpty {
                    allActions.append("Relaunched apps: \(relaunched.joined(separator: ", "))")
                }
            }
            let finalActions = allActions
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.firewallCurrentlyBlocked = false
                self.strictVPNOnlyActive = false
                self.wifiCurrentlyTurnedOff = false
                self.lastKilledAppURLs = []
                if isAutoRestore {
                    self.protectionState = .armed
                    self.pendingAutoArmOnVPNReconnect = false
                    var refreshedBaseline = self.snapshot
                    refreshedBaseline.publicIP = "—"
                    self.baselineSnapshot = refreshedBaseline
                    self.beginVPNConnectStabilizationWindow()
                    self.lastTriggerReason = nil
                } else {
                    self.protectionState = .disarmed
                    self.pendingAutoArmOnVPNReconnect = self.settings.autoArmOnLaunch || self.settings.smartAutoRestore
                    self.baselineSnapshot = nil
                    self.vpnConnectGraceUntil = nil
                    self.lastTriggerReason = nil
                }
                self.lastActionsTaken = finalActions
                self.lastError = res.errors.isEmpty ? nil : res.errors.joined(separator: " | ")

                let note = isAutoRestore
                    ? self.l10n.t("بازگردانی خودکار هوشمند پس از بازگشت اتصال امن", "Smart Auto-Restore after secure connection returned")
                    : self.l10n.t("بازگردانی دستی شبکه", "Manual network restore")

                self.appendArchive(
                    eventType: .restored,
                    previousPublicIP: nil,
                    triggered: false,
                    actions: finalActions,
                    note: note
                )

                if isAutoRestore {
                    self.engine.sendNotification(
                        title: self.l10n.t("✅ بازگردانی خودکار انجام شد", "✅ Smart Auto-Restore Complete"),
                        body: self.l10n.t("اتصال امن برگشت؛ فایروال باز شد و محافظت دوباره فعال است.", "Secure connection returned; firewall unlocked and protection re-armed.")
                    )
                }

                // Re-check network after Wi-Fi comes back up
                Task {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    await self.performCheck(isManual: false, triggeredByPathChange: false)
                }
            }
        }
    }

    private func performSmartAutoRestore() {
        performRestoreNow(isAutoRestore: true)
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

    // MARK: - Quick Leak Audit (IPv6 / Proxy Consistency / Open Ports)

    func runQuickLeakAudit() {
        leakAuditTask?.cancel()
        leakAuditReport.isRunning = true
        let ip = snapshot.publicIP
        let proxy = snapshot.systemProxy

        leakAuditTask = Task { [weak self] in
            guard let self else { return }
            let report = await self.leakAuditChecker.runAudit(currentPublicIP: ip, systemProxy: proxy)
            if Task.isCancelled { return }
            self.leakAuditReport = report
        }
    }

    // MARK: - Monitor-Only IP Alerts

    private func emitMonitorOnlyIPAlert(oldIP: String, newIP: String, oldCountry: String, oldCountryCode: String) {
        guard settings.monitorOnlyIPAlerts, protectionState != .triggered else { return }

        activeIPChangeBanner = IPChangeBanner(
            timestamp: Date(),
            oldIP: oldIP,
            newIP: newIP,
            oldCountry: oldCountry,
            newCountry: "",
            oldCountryCode: oldCountryCode,
            newCountryCode: "",
            isp: ""
        )

        if settings.monitorOnlyPlaySound {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }

        let title = l10n.t("🔔 تغییر IP شناسایی شد (فقط هشدار)", "🔔 Public IP Changed (Monitor-Only)")
        let body = "\(oldIP) → \(newIP)"
        engine.sendNotification(title: title, body: body)
    }

    func dismissIPChangeBanner() {
        activeIPChangeBanner = nil
    }

    // MARK: - GitHub Releases Update Checker

    func checkForUpdates(userInitiated: Bool = true) {
        if case .checking = updateState { return }
        if userInitiated {
            updateState = .checking
        }
        let current = AppInfo.version
        Task { [weak self] in
            guard let self else { return }
            let result = await self.updateChecker.checkLatestRelease(currentVersion: current)
            if !userInitiated {
                // In background checks, only surface updates or upToDate — never bother the user with offline errors
                if case .error = result { return }
            }
            self.updateState = result
        }
    }

    func openReleasePage() {
        if case .updateAvailable(let info) = updateState {
            NSWorkspace.shared.open(info.htmlURL)
        } else {
            NSWorkspace.shared.open(UpdateChecker.releasesPageURL)
        }
    }

    func downloadLatestRelease() {
        if case .updateAvailable(let info) = updateState {
            NSWorkspace.shared.open(info.downloadURL ?? info.htmlURL)
        } else {
            NSWorkspace.shared.open(UpdateChecker.releasesPageURL)
        }
    }

    func installLatestRelease() {
        guard case .updateAvailable(let info) = updateState else { return }
        guard info.downloadURL != nil else {
            openReleasePage()
            return
        }
        updateState = .downloading(progress: 0)
        Task { [weak self] in
            guard let self else { return }
            do {
                let appURL = try await self.updateChecker.downloadAndPrepareInstall(release: info) { progress in
                    Task { @MainActor [weak self] in
                        self?.updateState = .downloading(progress: progress)
                    }
                }
                self.updateState = .installing
                self.systemTelemetry.saveToDisk()
                try self.updateChecker.launchSwapAndRelaunch(newAppURL: appURL)
                try? await Task.sleep(nanoseconds: 300_000_000)
                NSApplication.shared.terminate(nil)
            } catch {
                self.updateState = .error(error.localizedDescription)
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
