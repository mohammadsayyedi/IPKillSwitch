import Foundation
import Network
import AppKit
import Combine
import UniformTypeIdentifiers
import IPKillSwitchCore

/// Why a network check was requested. Concurrent requests are merged.
struct CheckRequest: Equatable {
    var manual = false
    var pathChange = false

    func merged(with other: CheckRequest) -> CheckRequest {
        CheckRequest(manual: manual || other.manual, pathChange: pathChange || other.pathChange)
    }

    static let timer = CheckRequest()
    static let path = CheckRequest(pathChange: true)
    static let manualCheck = CheckRequest(manual: true)
}

/// Owns all state and every transition of the protection state machine:
///
///     disarmed --arm--> armed --trigger--> triggered --restore--> disarmed
///                         \--------------disarm------------------/
///
/// Every transition is persisted, so a crash or reboot never silently drops protection.
@MainActor
final class AppCoordinator: ObservableObject {
    @Published var snapshot = NetworkSnapshot()
    @Published var baselineSnapshot: NetworkSnapshot?
    @Published var protectionState: ProtectionState = .disarmed
    /// Mode of the current arming (settings may change while armed; this does not).
    @Published var activeMode: ProtectionMode?
    @Published var settings = AppSettings() {
        didSet { settingsDidChange(from: oldValue) }
    }
    @Published var archive: [IPArchiveEntry] = []
    @Published var lastTriggerReason: String?
    @Published var lastActionsTaken: [String] = []
    @Published var lastError: String?
    @Published var lastWarning: String?
    @Published var isCheckingNow = false
    /// Arming or restoring is in progress; trigger evaluation is paused meanwhile.
    @Published var isBusy = false
    @Published var helperInstalled = false
    @Published var helperStatus: HelperStatus?
    @Published var firewallCurrentlyBlocked = false
    @Published var wifiCurrentlyTurnedOff = false
    @Published var launchAtLoginEnabled = false
    /// pf plan currently enforced by VPN Lock (nil when not in VPN Lock).
    @Published var vpnLockPlan: FirewallLockPlan?
    @Published var endpointCandidates: [EndpointCandidate] = []

    var isHelperReady: Bool { helperStatus?.helperVersion == FirewallController.expectedHelperVersion }
    var helperNeedsReinstall: Bool { helperInstalled && !isHelperReady }
    var l10n: L10n { L10n(lang: settings.language) }

    private let inspector = NetworkInspector()
    private let firewall = FirewallController()
    private let engine: KillSwitchEngine
    private let launchAgent = LaunchAgentManager()
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.ipkillswitch.pathmonitor", qos: .userInitiated)
    private var pollingTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?

    private var checkInFlight = false
    private var pendingCheck: CheckRequest?
    private var hasRecordedInitial = false
    private var lastPublicFetch: Date?
    private var lastFirewallVerify: Date?
    private var isLoading = true
    /// Set when an armed VPN Lock was restored at launch; the first verification re-locks instead of firing.
    private var relockPendingAfterLaunch = false

    private let settingsStore: JSONFileStore<AppSettings>
    private let archiveStore: JSONFileStore<[IPArchiveEntry]>
    private let stateStore: JSONFileStore<PersistedProtectionState>

    static let maxArchiveEntries = 5000
    static let firewallVerifyInterval: TimeInterval = 10

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("IPKillSwitch", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        settingsStore = JSONFileStore(url: base.appendingPathComponent("settings.json"))
        archiveStore = JSONFileStore(url: base.appendingPathComponent("ip_archive.json"))
        stateStore = JSONFileStore(url: base.appendingPathComponent("protection_state.json"))
        engine = KillSwitchEngine(firewall: firewall)

        loadSettings()
        loadArchive()
        restoreProtectionState()
        isLoading = false

        launchAtLoginEnabled = launchAgent.isEnabled()
        AppDelegate.sharedHideDockWhenClosed = settings.hideDockWhenClosed
        KillSwitchEngine.requestNotificationPermission()
        startMonitoring()
    }

    deinit {
        pathMonitor.cancel()
        pollingTask?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    // MARK: - Monitoring

    private func startMonitoring() {
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in self?.requestCheck(.path) }
        }
        pathMonitor.start(queue: monitorQueue)

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.requestCheck(.path) }
        }

        startPolling()

        Task {
            await refreshHelperStatus()
            requestCheck(.path)
            if settings.autoArmOnLaunch && protectionState == .disarmed {
                await armAsync()
            }
        }
    }

    /// One loop for all periodic work. The interval is re-read every second, so
    /// arming switches to the fast interval immediately without restarting anything.
    private func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            var elapsed: Double = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { break }
                elapsed += 1
                let interval = self.protectionState == .disarmed
                    ? self.settings.effectiveIdleInterval
                    : self.settings.effectiveArmedInterval
                if elapsed >= interval {
                    elapsed = 0
                    self.requestCheck(.timer)
                }
            }
        }
    }

    func manualRefresh() {
        requestCheck(.manualCheck)
    }

    /// Runs checks one at a time. Requests that arrive while a check is running are
    /// merged into one follow-up check, so path events, timers and wake-ups can never
    /// interleave and compare against half-updated state.
    func requestCheck(_ request: CheckRequest) {
        if checkInFlight {
            pendingCheck = pendingCheck.map { $0.merged(with: request) } ?? request
            return
        }
        checkInFlight = true
        isCheckingNow = true
        Task {
            var next: CheckRequest? = request
            while let current = next {
                await self.performCheck(current)
                next = self.pendingCheck
                self.pendingCheck = nil
            }
            self.checkInFlight = false
            self.isCheckingNow = false
        }
    }

    private func performCheck(_ request: CheckRequest) async {
        if protectionState == .triggered {
            await verifyFirewallHolds(force: request.pathChange)
            if !request.manual { return }
        }

        let previous = snapshot
        snapshot = await inspectLocalDetached()

        // 1. Local triggers first: no network round trip needed.
        if protectionState == .armed, !isBusy, let baseline = baselineSnapshot {
            if let decision = TriggerEvaluator.evaluateLocal(baseline: baseline, current: snapshot, settings: settings) {
                fireKillSwitch(decision)
                return
            }
            if activeMode == .vpnLock {
                await maintainVPNLock(force: request.pathChange)
                if protectionState != .armed { return }
            }
        }

        // 2. Public IP: always while armed; while disarmed only on events or slowly.
        let armed = protectionState == .armed
        let idleDue = lastPublicFetch.map { Date().timeIntervalSince($0) >= settings.effectiveIdleInterval } ?? true
        guard armed || request.manual || request.pathChange || idleDue else {
            logObservation(previous: previous, request: request)
            return
        }

        var observation = await inspector.fetchPublicIPs(includeIPv6: snapshot.egressInterfaceV6 != nil)
        lastPublicFetch = Date()

        if protectionState == .armed, !isBusy, let baseline = baselineSnapshot {
            // Under a verified VPN Lock the lookup can only leave through the tunnel,
            // so a new address is an exit rotation of the VPN provider, not a leak.
            let tunnelEnforced = vpnLockPlan.map { plan in
                (helperStatus?.lockActive ?? false)
                    && snapshot.egressInterfaceV4.map { plan.tunnels.contains($0) } ?? false
            } ?? false
            var outcome = TriggerEvaluator.evaluatePublic(
                baseline: baseline, current: snapshot, observation: observation, settings: settings,
                isRecheck: false, tunnelEnforced: tunnelEnforced
            )
            if outcome == .recheck {
                observation = await inspector.fetchPublicIPs(includeIPv6: snapshot.egressInterfaceV6 != nil)
                if protectionState == .armed, !isBusy, let baseline = baselineSnapshot {
                    outcome = TriggerEvaluator.evaluatePublic(
                        baseline: baseline, current: snapshot, observation: observation, settings: settings,
                        isRecheck: true, tunnelEnforced: tunnelEnforced
                    )
                } else {
                    outcome = .noChange
                }
            }
            if case .trigger(let decision) = outcome {
                applyPublic(observation)
                fireKillSwitch(decision)
                return
            }
        }

        applyPublic(observation)
        logObservation(previous: previous, request: request)
    }

    private func inspectLocalDetached() async -> NetworkSnapshot {
        let base = snapshot
        let inspector = self.inspector
        return await Task.detached(priority: .userInitiated) {
            inspector.inspectLocal(into: base)
        }.value
    }

    private func applyPublic(_ observation: PublicIPObservation) {
        let oldDisplay = snapshot.publicIP
        snapshot.publicIPv4 = observation.v4.displayValue
        snapshot.publicIPv6 = observation.v6.displayValue
        let newDisplay = snapshot.publicIP

        if newDisplay != oldDisplay {
            snapshot.isp = ""
            snapshot.country = ""
            snapshot.city = ""
        }
        guard settings.fetchGeoInfo, newDisplay != "—", newDisplay != oldDisplay || snapshot.isp.isEmpty else { return }
        Task { [weak self] in
            guard let self, let geo = await self.inspector.fetchGeoInfo(for: newDisplay) else { return }
            if self.snapshot.publicIP == newDisplay {
                self.snapshot.isp = geo.isp
                self.snapshot.country = geo.country
                self.snapshot.city = geo.city
            }
            self.enrichRecentArchiveEntries(for: newDisplay, geo: geo)
        }
    }

    private func logObservation(previous: NetworkSnapshot, request: CheckRequest) {
        if !hasRecordedInitial {
            guard snapshot.publicIP != "—" || snapshot.localIP != nil else { return }
            hasRecordedInitial = true
            appendArchive(eventType: .initial, previousPublicIP: nil, triggered: false, actions: [],
                          note: snapshot.publicIP == "—" ? "Offline / no public IP" : nil)
            return
        }
        if request.manual {
            let prev = previous.publicIP != snapshot.publicIP ? previous.publicIP : nil
            appendArchive(eventType: .manualCheck, previousPublicIP: prev, triggered: false, actions: [], note: nil)
        } else if let old = previous.publicIPv4, let new = snapshot.publicIPv4, old != new {
            appendArchive(eventType: .publicIPChanged, previousPublicIP: old, triggered: false, actions: [], note: nil)
        } else if let old = previous.wifiSSID, let new = snapshot.wifiSSID, old != new {
            appendArchive(eventType: .wifiChanged, previousPublicIP: nil, triggered: false, actions: [], note: "\(old) → \(new)")
        } else if let old = previous.localIP, let new = snapshot.localIP, old != new {
            appendArchive(eventType: .localIPChanged, previousPublicIP: nil, triggered: false, actions: [], note: "\(old) → \(new)")
        } else if previous.vpnActive && !snapshot.vpnActive {
            appendArchive(eventType: .vpnDropped, previousPublicIP: nil, triggered: false, actions: [], note: nil)
        }
    }

    // MARK: - Arm / Disarm

    func toggleArm() {
        switch protectionState {
        case .disarmed: armProtection()
        case .armed, .triggered: restoreNetworkAndDisarm()
        }
    }

    func armProtection() {
        Task { await armAsync() }
    }

    /// Takes a fresh observation and locks onto it. In VPN Lock mode the pf lock is
    /// applied before the state becomes "armed"; if that fails, nothing is armed.
    func armAsync() async {
        guard !isBusy, protectionState != .triggered else { return }
        isBusy = true
        defer { isBusy = false }
        lastError = nil
        lastWarning = nil
        lastTriggerReason = nil
        lastActionsTaken = []

        snapshot = await inspectLocalDetached()
        let observation = await inspector.fetchPublicIPs(includeIPv6: snapshot.egressInterfaceV6 != nil)
        lastPublicFetch = Date()
        applyPublic(observation)

        if case .conflicting = observation.v4 {
            lastError = l10n.t(
                "سرویس‌های تشخیص IP پاسخ متفاوت دادند؛ چند ثانیه بعد دوباره تلاش کنید.",
                "IP lookup services disagree; try again in a few seconds."
            )
            return
        }

        let baseline = snapshot
        let mode = settings.protectionMode
        var plan: FirewallLockPlan?

        switch mode {
        case .reactive:
            guard baseline.publicIPv4 != nil || baseline.publicIPv6 != nil else {
                lastError = l10n.t(
                    "IP عمومی قابل تشخیص نیست (اینترنت قطع است؟). بدون IP مبنا، محافظت واکنشی قابل اعتماد نیست.",
                    "Public IP could not be determined (offline?). Reactive mode needs a baseline IP."
                )
                return
            }
            if baseline.ipv6LeakSuspected {
                lastWarning = l10n.t(
                    "هشدار: IPv6 از VPN عبور نمی‌کند. حالت «قفل VPN» این نشت را مسدود می‌کند.",
                    "Warning: IPv6 bypasses your VPN. VPN Lock mode blocks this leak."
                )
            }

        case .vpnLock:
            await refreshHelperStatus()
            guard isHelperReady else {
                lastError = l10n.t(
                    "برای قفل VPN ابتدا «ابزار فایروال» را از تنظیمات نصب کنید.",
                    "Install the firewall helper in Settings before using VPN Lock."
                )
                return
            }
            guard let tunnel = baseline.activeTunnel else {
                lastError = l10n.t(
                    "هیچ تونل VPN فعالی ترافیک را حمل نمی‌کند. اول VPN را وصل کنید یا حالت «واکنشی» را انتخاب کنید.",
                    "No VPN tunnel is carrying traffic. Connect your VPN first, or switch to Reactive mode."
                )
                return
            }
            let endpoints = vpnEndpoints(for: baseline)
            guard !endpoints.isEmpty else {
                await detectEndpointCandidates()
                lastError = l10n.t(
                    "آدرس سرور VPN پیدا نشد. در تنظیمات، بخش قفل VPN، آن را اضافه کنید.",
                    "VPN server address not found. Add it under Settings → VPN Lock."
                )
                return
            }
            let candidate = FirewallLockPlan(
                mode: .vpn,
                allowLAN: settings.allowLANInFirewall,
                persist: settings.persistLockAcrossReboot,
                tunnels: [tunnel],
                endpoints: endpoints
            )
            let firewall = self.firewall
            let res = await Task.detached { firewall.lock(candidate) }.value
            guard res.success else {
                lastError = l10n.t("فعال‌سازی قفل VPN ناموفق بود: ", "VPN Lock failed: ") + res.message
                return
            }
            plan = candidate
            await refreshHelperStatus()
        }

        baselineSnapshot = baseline
        activeMode = mode
        vpnLockPlan = plan
        firewallCurrentlyBlocked = false
        protectionState = .armed
        lastFirewallVerify = Date()
        persistState()
        appendArchive(
            eventType: .armed, previousPublicIP: nil, triggered: false,
            actions: plan.map { ["pf VPN Lock: tunnel \($0.tunnels.joined(separator: ", ")), server \($0.endpoints.joined(separator: ", "))"] } ?? [],
            note: mode.title(lang: settings.language)
        )
    }

    /// Manual + auto-detected VPN server addresses, validated.
    private func vpnEndpoints(for snap: NetworkSnapshot) -> [String] {
        var set = Set(settings.vpnEndpoints.compactMap { IPAddressTools.canonical($0) }.filter(IPAddressTools.isUsableEndpoint))
        if settings.autoDetectVPNEndpoints {
            set.formUnion(snap.vpnServerAddresses.filter(IPAddressTools.isUsableEndpoint))
        }
        return set.sorted()
    }

    func disarmProtection() {
        restoreNetworkAndDisarm()
    }

    /// Removes every pf lock and turns Wi-Fi back on. The state only changes to
    /// "disarmed" if the firewall was really unlocked; otherwise it stays protected.
    func restoreNetworkAndDisarm() {
        guard !isBusy else { return }
        isBusy = true

        let needsUnlock = firewallCurrentlyBlocked || vpnLockPlan != nil || (helperStatus?.lockActive ?? false)
        let restoreWiFiDevice = wifiCurrentlyTurnedOff ? (snapshot.wifiDevice ?? inspector.detectWiFiDevice()) : nil
        let firewall = self.firewall
        let engine = self.engine

        Task {
            let result = await Task.detached { () -> (unlock: FirewallController.Outcome?, wifi: (Bool, String)?) in
                let unlock = needsUnlock ? firewall.unlock() : nil
                let wifi = restoreWiFiDevice.map { engine.turnWiFiOn(device: $0) }
                return (unlock, wifi)
            }.value

            var actions: [String] = []
            var errors: [String] = []
            if let unlock = result.unlock {
                if unlock.success { actions.append("pf firewall restored") } else { errors.append("Firewall restore failed: \(unlock.message)") }
            }
            if let wifi = result.wifi, let device = restoreWiFiDevice {
                if wifi.0 { actions.append("Wi-Fi (\(device)) turned ON") } else { errors.append("Wi-Fi on failed: \(wifi.1)") }
            }

            if let unlock = result.unlock, !unlock.success {
                // Still locked: stay in the protected state and tell the user.
                self.lastError = errors.joined(separator: " | ")
                self.isBusy = false
                await self.refreshHelperStatus()
                return
            }

            self.firewallCurrentlyBlocked = false
            if result.wifi?.0 == true { self.wifiCurrentlyTurnedOff = false }
            self.vpnLockPlan = nil
            self.protectionState = .disarmed
            self.activeMode = nil
            self.baselineSnapshot = nil
            self.lastTriggerReason = nil
            self.lastActionsTaken = actions
            self.lastError = errors.isEmpty ? nil : errors.joined(separator: " | ")
            self.persistState()
            self.appendArchive(eventType: .restored, previousPublicIP: nil, triggered: false, actions: actions,
                               note: self.l10n.t("بازگردانی دستی شبکه", "Manual network restore"))
            self.isBusy = false
            await self.refreshHelperStatus()

            try? await Task.sleep(nanoseconds: 2_500_000_000)
            self.requestCheck(.path)
        }
    }

    func triggerManualKillSwitch() {
        fireKillSwitch(TriggerDecision(
            eventType: .killSwitchTriggered,
            reason: l10n.t("تست دستی کیل سوییچ", "Manual Kill Switch Test"),
            previousPublicIP: snapshot.publicIP
        ))
    }

    private func fireKillSwitch(_ decision: TriggerDecision) {
        guard protectionState != .triggered else { return }
        protectionState = .triggered
        lastTriggerReason = decision.reason
        lastError = nil
        persistState()

        let currentSettings = settings
        let device = snapshot.wifiDevice ?? inspector.detectWiFiDevice()
        let engine = self.engine

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                engine.execute(settings: currentSettings, wifiDevice: device, reason: decision.reason)
            }.value

            self.lastActionsTaken = result.actionsTaken
            if result.firewallBlocked {
                self.firewallCurrentlyBlocked = true
                self.vpnLockPlan = nil  // replaced by the stricter block ruleset
            }
            self.wifiCurrentlyTurnedOff = result.wifiTurnedOff
            if !result.errors.isEmpty {
                var message = result.errors.joined(separator: " | ")
                if !result.firewallBlocked, self.vpnLockPlan != nil {
                    message += " | " + self.l10n.t("قفل VPN همچنان فعال است و ترافیک خارج از VPN را مسدود می‌کند.",
                                                   "VPN Lock is still active and blocks all traffic outside the VPN.")
                }
                self.lastError = message
            }
            self.lastFirewallVerify = Date()
            self.persistState()
            self.appendArchive(eventType: decision.eventType, previousPublicIP: decision.previousPublicIP,
                               triggered: true, actions: result.actionsTaken, note: decision.reason)
            await self.refreshHelperStatus()
        }
    }

    // MARK: - VPN Lock maintenance and tamper detection

    /// While armed in VPN Lock:
    /// * if pf no longer enforces our rules (someone ran `pfctl -d` or reloaded
    ///   pf.conf), fire the kill switch, which re-applies a full block;
    /// * if the VPN reconnected on a different tunnel interface, extend the lock to it.
    ///   This is safe: under the lock the only reachable outside hosts are the trusted
    ///   VPN servers, so a new tunnel can only have been built through one of them.
    private func maintainVPNLock(force: Bool) async {
        guard var plan = vpnLockPlan, isHelperReady else { return }
        // Tunnel adoption must not wait for the verify interval.
        let needsAdoption = snapshot.activeTunnel.map { !plan.tunnels.contains($0) } ?? false
        if !force, !needsAdoption, let last = lastFirewallVerify,
           Date().timeIntervalSince(last) < Self.firewallVerifyInterval {
            return
        }
        lastFirewallVerify = Date()

        let firewall = self.firewall
        let status = await Task.detached { firewall.status() }.value
        helperStatus = status ?? helperStatus
        guard let status else { return }

        if !status.lockActive && relockPendingAfterLaunch {
            // First check after a restart/reboot without a persisted lock: put the
            // VPN Lock back (on the current tunnel, if there is one) before judging.
            relockPendingAfterLaunch = false
            let tunnels = Array(Set(plan.tunnels + (snapshot.activeTunnel.map { [$0] } ?? [])))
            let endpoints = Array(Set(plan.endpoints).union(vpnEndpoints(for: snapshot)))
            let relock = FirewallLockPlan(mode: .vpn, allowLAN: plan.allowLAN, persist: plan.persist,
                                          tunnels: tunnels, endpoints: endpoints)
            let res = await Task.detached { firewall.lock(relock) }.value
            if res.success {
                vpnLockPlan = relock
                persistState()
                helperStatus = await Task.detached { firewall.status() }.value ?? helperStatus
                return
            }
        }
        relockPendingAfterLaunch = false

        if !status.lockActive {
            fireKillSwitch(TriggerDecision(
                eventType: .firewallTampered,
                reason: l10n.t("قوانین فایروال قفل VPN از بیرون حذف شد", "VPN Lock firewall rules were removed externally"),
                previousPublicIP: snapshot.publicIP
            ))
            return
        }

        if let tunnel = snapshot.activeTunnel, !plan.tunnels.contains(tunnel) {
            var tunnels = plan.tunnels + [tunnel]
            if tunnels.count > FirewallLockPlan.maxTunnels { tunnels.removeFirst(tunnels.count - FirewallLockPlan.maxTunnels) }
            let endpoints = Array(Set(plan.endpoints).union(vpnEndpoints(for: snapshot)))
            plan = FirewallLockPlan(mode: .vpn, allowLAN: plan.allowLAN, persist: plan.persist, tunnels: tunnels, endpoints: endpoints)
            let newPlan = plan
            let res = await Task.detached { firewall.lock(newPlan) }.value
            if res.success {
                vpnLockPlan = newPlan
                persistState()
                appendArchive(eventType: .armed, previousPublicIP: nil, triggered: false,
                              actions: ["pf VPN Lock extended to \(tunnel)"],
                              note: l10n.t("VPN روی تونل جدید وصل شد", "VPN reconnected on a new tunnel"))
            } else {
                lastError = l10n.t("افزودن تونل جدید به قفل VPN ناموفق بود: ", "Could not extend VPN Lock to the new tunnel: ") + res.message
            }
        }
    }

    /// While triggered: make sure the block is still in place; re-apply it if not.
    private func verifyFirewallHolds(force: Bool) async {
        guard firewallCurrentlyBlocked, isHelperReady else { return }
        if !force, let last = lastFirewallVerify, Date().timeIntervalSince(last) < Self.firewallVerifyInterval { return }
        lastFirewallVerify = Date()
        let firewall = self.firewall
        let plan = FirewallLockPlan.block(allowLAN: settings.allowLANInFirewall, persist: settings.persistLockAcrossReboot)
        let status = await Task.detached { firewall.status() }.value
        if let status, !status.lockActive {
            let res = await Task.detached { firewall.lock(plan) }.value
            appendArchive(eventType: .firewallTampered, previousPublicIP: nil, triggered: true,
                          actions: res.success ? ["pf block re-applied"] : [],
                          note: res.success ? nil : res.message)
            if !res.success { lastError = res.message }
        }
        helperStatus = await Task.detached { firewall.status() }.value ?? status
    }

    // MARK: - Helper management

    func refreshHelperStatus() async {
        let firewall = self.firewall
        let (installed, status) = await Task.detached { (firewall.isHelperInstalled, firewall.status()) }.value
        helperInstalled = installed
        helperStatus = status
    }

    func installHelper() {
        guard !isBusy else { return }
        isBusy = true
        let firewall = self.firewall
        Task {
            let res = await Task.detached { firewall.installHelper() }.value
            self.lastError = res.success ? nil : res.message
            self.isBusy = false
            await self.refreshHelperStatus()
        }
    }

    func uninstallHelper() {
        guard !isBusy, protectionState == .disarmed else {
            lastError = l10n.t("ابتدا محافظت را غیرفعال کنید.", "Disarm protection first.")
            return
        }
        isBusy = true
        let firewall = self.firewall
        Task {
            let res = await Task.detached { firewall.uninstallHelper() }.value
            self.lastError = res.success ? nil : res.message
            self.isBusy = false
            await self.refreshHelperStatus()
        }
    }

    func detectEndpointCandidates() async {
        let inspector = self.inspector
        let ip = snapshot.localIP
        endpointCandidates = await Task.detached { inspector.endpointCandidates(physicalIP: ip) }.value
    }

    // MARK: - Launch at Login

    func setLaunchAtLogin(_ enabled: Bool) {
        let res = enabled ? launchAgent.enable() : launchAgent.disable()
        launchAtLoginEnabled = launchAgent.isEnabled()
        lastError = res.success ? nil : res.error
    }

    // MARK: - Whitelists, endpoints and target apps

    func addTrustedIP(_ ip: String) {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "—", !settings.trustedPublicIPs.contains(trimmed) else { return }
        let base = String(trimmed.split(separator: "/").first ?? "")
        guard IPAddressTools.isValid(base) else {
            lastError = l10n.t("IP یا رنج نامعتبر: \(trimmed)", "Invalid IP or range: \(trimmed)")
            return
        }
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

    func addVPNEndpoint(_ address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let canonical = IPAddressTools.canonical(trimmed), IPAddressTools.isUsableEndpoint(canonical) else {
            lastError = l10n.t("آدرس سرور VPN باید یک IP معتبر باشد: \(trimmed)", "VPN server must be a valid IP address: \(trimmed)")
            return
        }
        guard !settings.vpnEndpoints.contains(canonical) else { return }
        settings.vpnEndpoints.append(canonical)
    }

    func removeVPNEndpoint(_ address: String) {
        settings.vpnEndpoints.removeAll { $0 == address }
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

    // MARK: - Archive

    private func appendArchive(eventType: IPEventType, previousPublicIP: String?, triggered: Bool, actions: [String], note: String?) {
        let entry = IPArchiveEntry(
            publicIP: snapshot.publicIP,
            publicIPv6: snapshot.publicIPv6,
            previousPublicIP: previousPublicIP,
            localIP: snapshot.localIPDisplay,
            wifiSSID: snapshot.wifiDisplay(l10n),
            interfaceName: snapshot.interfaceDisplay,
            vpnActive: snapshot.vpnActive,
            isp: snapshot.isp.isEmpty ? nil : snapshot.isp,
            location: snapshot.locationSummary.isEmpty ? nil : snapshot.locationSummary,
            eventType: eventType,
            killSwitchTriggered: triggered,
            actionsTaken: actions,
            note: note
        )
        archive.insert(entry, at: 0)
        if archive.count > Self.maxArchiveEntries {
            archive.removeLast(archive.count - Self.maxArchiveEntries)
        }
        saveArchive()
    }

    private func enrichRecentArchiveEntries(for ip: String, geo: GeoIPInfo) {
        let loc = [geo.city, geo.country].filter { !$0.isEmpty }.joined(separator: ", ")
        var changed = false
        for idx in archive.indices.prefix(5) where archive[idx].publicIP == ip && (archive[idx].isp == nil || archive[idx].location == nil) {
            if !geo.isp.isEmpty { archive[idx].isp = geo.isp }
            if !loc.isEmpty { archive[idx].location = loc }
            changed = true
        }
        if changed { saveArchive() }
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
        do {
            try ArchiveExporter.csv(archive).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func exportArchiveJSON() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ip-killswitch-archive.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try JSONFileStore<[IPArchiveEntry]>(url: url).save(archive)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: - Persistence

    private func settingsDidChange(from oldValue: AppSettings) {
        guard !isLoading, oldValue != settings else { return }
        do {
            try settingsStore.save(settings)
        } catch {
            lastError = "Settings could not be saved: \(error.localizedDescription)"
        }
        AppDelegate.sharedHideDockWhenClosed = settings.hideDockWhenClosed
    }

    private func loadSettings() {
        switch settingsStore.load() {
        case .loaded(let s):
            settings = s
            // Re-save so a migrated schema is written back.
            try? settingsStore.save(s)
        case .corrupt(let backup):
            lastError = "Settings file was unreadable and has been reset. Backup: \(backup?.lastPathComponent ?? "-")"
        case .missing:
            break
        }
    }

    private func loadArchive() {
        switch archiveStore.load() {
        case .loaded(let entries): archive = entries
        case .corrupt(let backup):
            lastError = "Archive file was unreadable; it was kept as \(backup?.lastPathComponent ?? "-")."
        case .missing: break
        }
    }

    private func saveArchive() {
        do {
            try archiveStore.save(archive)
        } catch {
            lastError = "Archive could not be saved: \(error.localizedDescription)"
        }
    }

    private func persistState() {
        let state = PersistedProtectionState(
            state: protectionState,
            mode: activeMode ?? settings.protectionMode,
            baseline: baselineSnapshot,
            activePlan: firewallCurrentlyBlocked
                ? .block(allowLAN: settings.allowLANInFirewall, persist: settings.persistLockAcrossReboot)
                : vpnLockPlan,
            lastTriggerReason: lastTriggerReason,
            firewallBlocked: firewallCurrentlyBlocked,
            wifiTurnedOff: wifiCurrentlyTurnedOff
        )
        do {
            try stateStore.save(state)
        } catch {
            lastError = "Protection state could not be saved: \(error.localizedDescription)"
        }
    }

    /// Restores the protection state after a crash, a KeepAlive restart or a reboot.
    /// pf rules outlive the app (and, with the boot guard, a reboot), so the UI must
    /// reflect them instead of pretending to be disarmed.
    private func restoreProtectionState() {
        guard case .loaded(let saved) = stateStore.load() else { return }
        switch saved.state {
        case .disarmed:
            wifiCurrentlyTurnedOff = saved.wifiTurnedOff
        case .armed:
            protectionState = .armed
            activeMode = saved.mode
            baselineSnapshot = saved.baseline
            vpnLockPlan = saved.mode == .vpnLock ? saved.activePlan : nil
            // Force a firewall verification on the first check.
            lastFirewallVerify = nil
            relockPendingAfterLaunch = saved.mode == .vpnLock
            if saved.baseline == nil {
                // Cannot compare without a baseline: fail closed.
                protectionState = .disarmed
                fireKillSwitchAfterLaunch(reason: "Protection state was incomplete after restart")
            }
        case .triggered:
            protectionState = .triggered
            activeMode = saved.mode
            lastTriggerReason = saved.lastTriggerReason
            firewallCurrentlyBlocked = saved.firewallBlocked
            wifiCurrentlyTurnedOff = saved.wifiTurnedOff
            vpnLockPlan = saved.firewallBlocked ? nil : saved.activePlan
        }
    }

    private func fireKillSwitchAfterLaunch(reason: String) {
        Task { @MainActor in
            self.protectionState = .armed
            self.fireKillSwitch(TriggerDecision(eventType: .killSwitchTriggered, reason: reason))
        }
    }
}
