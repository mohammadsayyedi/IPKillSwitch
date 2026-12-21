import Testing
@testable import IPKillSwitchCore

private func makeSnapshot(
    v4: String? = "203.0.113.10",
    v6: String? = nil,
    local: String? = "192.168.1.20",
    physical: String? = "en0",
    router: String? = "192.168.1.1",
    egress4: String? = "en0",
    egress6: String? = nil,
    ssid: String? = "Office",
    wifiOn: Bool? = true
) -> NetworkSnapshot {
    var s = NetworkSnapshot()
    s.publicIPv4 = v4
    s.publicIPv6 = v6
    s.localIP = local
    s.physicalInterface = physical
    s.routerIP = router
    s.egressInterfaceV4 = egress4
    s.egressInterfaceV6 = egress6
    s.wifiDevice = "en0"
    s.wifiSSID = ssid
    s.wifiPowerOn = wifiOn
    if let e = egress4, IPAddressTools.isTunnelInterface(e) { s.vpnInterfaces = [e] }
    return s
}

private func english() -> AppSettings {
    var s = AppSettings()
    s.language = .english
    return s
}

@Suite("Public IP consensus")
struct ConsensusTests {
    @Test func emptyIsUnknown() {
        #expect(PublicIPConsensus.resolve([]) == .unknown)
        #expect(PublicIPConsensus.resolve(["garbage", "<html>"]) == .unknown)
    }

    @Test func singleAnswer() {
        #expect(PublicIPConsensus.resolve(["1.2.3.4"]) == .single("1.2.3.4"))
    }

    @Test func twoOfThreeAgree() {
        #expect(PublicIPConsensus.resolve(["1.2.3.4", "5.6.7.8", "1.2.3.4"]) == .agreed("1.2.3.4"))
        #expect(PublicIPConsensus.isDecisive(["1.2.3.4", "1.2.3.4"]))
        #expect(!PublicIPConsensus.isDecisive(["1.2.3.4", "5.6.7.8"]))
    }

    @Test func disagreementIsConflicting() {
        #expect(PublicIPConsensus.resolve(["1.2.3.4", "5.6.7.8"]) == .conflicting(["1.2.3.4", "5.6.7.8"]))
    }

    @Test func ipv6InSamePrefixAgrees() {
        let r = PublicIPConsensus.resolve(["2a01:4f8:1:2::a", "2a01:4f8:1:2::b"])
        guard case .agreed = r else {
            Issue.record("expected agreed, got \(r)")
            return
        }
    }

    @Test func invalidAnswersAreIgnored() {
        #expect(PublicIPConsensus.resolve(["1.2.3.4", "error", "1.2.3.4"]) == .agreed("1.2.3.4"))
    }
}

@Suite("Local triggers")
struct LocalTriggerTests {
    let settings = english()

    @Test func noChangeNoTrigger() {
        let s = makeSnapshot()
        #expect(TriggerEvaluator.evaluateLocal(baseline: s, current: s, settings: settings) == nil)
    }

    @Test func wifiChangeTriggers() {
        let d = TriggerEvaluator.evaluateLocal(baseline: makeSnapshot(), current: makeSnapshot(ssid: "Cafe"), settings: settings)
        #expect(d?.eventType == .wifiChanged)
    }

    @Test func unknownSSIDNeverTriggers() {
        // v1 bug: "Connected (en0)" vs a real SSID looked like a Wi-Fi change.
        #expect(TriggerEvaluator.evaluateLocal(baseline: makeSnapshot(ssid: nil), current: makeSnapshot(ssid: "Office"), settings: settings) == nil)
        #expect(TriggerEvaluator.evaluateLocal(baseline: makeSnapshot(ssid: "Office"), current: makeSnapshot(ssid: nil), settings: settings) == nil)
    }

    @Test func wifiOffAloneDoesNotTrigger() {
        let off = makeSnapshot(local: nil, physical: nil, router: nil, egress4: nil, ssid: nil, wifiOn: false)
        #expect(TriggerEvaluator.evaluateLocal(baseline: makeSnapshot(), current: off, settings: settings) == nil)
    }

    @Test func trustedSSIDDoesNotTrigger() {
        var s = settings
        s.trustedWiFiSSIDs = ["Cafe"]
        let current = makeSnapshot(local: "10.0.0.5", router: "10.0.0.1", ssid: "Cafe")
        #expect(TriggerEvaluator.evaluateLocal(baseline: makeSnapshot(), current: current, settings: s) == nil)
    }

    @Test func localIPChangeTriggers() {
        let d = TriggerEvaluator.evaluateLocal(baseline: makeSnapshot(), current: makeSnapshot(local: "192.168.1.99"), settings: settings)
        #expect(d?.eventType == .localIPChanged)
    }

    @Test func interfaceChangeTriggers() {
        // Wi-Fi -> Ethernet with the same subnet and SSID unknown.
        let d = TriggerEvaluator.evaluateLocal(
            baseline: makeSnapshot(ssid: nil),
            current: makeSnapshot(physical: "en7", egress4: "en7", ssid: nil),
            settings: settings
        )
        #expect(d?.eventType == .localIPChanged)
    }

    @Test func gatewayChangeTriggers() {
        let d = TriggerEvaluator.evaluateLocal(baseline: makeSnapshot(ssid: nil), current: makeSnapshot(router: "192.168.1.254", ssid: nil), settings: settings)
        #expect(d?.eventType == .localIPChanged)
    }

    @Test func localChangeRespectsToggle() {
        var s = settings
        s.triggerOnLocalIPChange = false
        #expect(TriggerEvaluator.evaluateLocal(baseline: makeSnapshot(), current: makeSnapshot(local: "192.168.1.99"), settings: s) == nil)
    }

    @Test func vpnDropTriggersByDefault() {
        let up = makeSnapshot(egress4: "utun5")
        let down = makeSnapshot(egress4: "en0")
        #expect(AppSettings().triggerOnVPNDrop)
        #expect(TriggerEvaluator.evaluateLocal(baseline: up, current: down, settings: settings)?.eventType == .vpnDropped)
    }

    @Test func vpnDropRespectsToggle() {
        var s = settings
        s.triggerOnVPNDrop = false
        #expect(TriggerEvaluator.evaluateLocal(baseline: makeSnapshot(egress4: "utun5"), current: makeSnapshot(egress4: "en0"), settings: s) == nil)
    }

    @Test func ipv6LeakAlwaysTriggers() {
        var s = settings
        s.triggerOnVPNDrop = false
        s.triggerOnPublicIPChange = false
        let base = makeSnapshot(egress4: "utun5", egress6: nil)
        let leak = makeSnapshot(egress4: "utun5", egress6: "en0")
        #expect(leak.ipv6LeakSuspected)
        #expect(TriggerEvaluator.evaluateLocal(baseline: base, current: leak, settings: s)?.eventType == .ipv6Leak)
    }

    @Test func ipv6ThroughTunnelIsNotALeak() {
        let base = makeSnapshot(egress4: "utun5")
        let fine = makeSnapshot(egress4: "utun5", egress6: "utun5")
        #expect(!fine.ipv6LeakSuspected)
        #expect(TriggerEvaluator.evaluateLocal(baseline: base, current: fine, settings: settings) == nil)
    }

    @Test func reasonIsLocalised() {
        var s = settings
        s.language = .persian
        let d = TriggerEvaluator.evaluateLocal(baseline: makeSnapshot(), current: makeSnapshot(ssid: "Cafe"), settings: s)
        #expect(d?.reason.contains("Wi-Fi") == true)
        #expect(d?.reason.contains("تغییر") == true)
    }
}

@Suite("Public triggers")
struct PublicTriggerTests {
    let settings = english()
    let base = makeSnapshot(v4: "203.0.113.10")

    private func obs(_ v4: ConsensusResult, _ v6: ConsensusResult = .unknown) -> PublicIPObservation {
        PublicIPObservation(v4: v4, v6: v6)
    }

    @Test func sameIPNoTrigger() {
        #expect(TriggerEvaluator.evaluatePublic(baseline: base, current: base, observation: obs(.agreed("203.0.113.10")), settings: settings, isRecheck: false) == .noChange)
    }

    @Test func agreedChangeTriggers() {
        let r = TriggerEvaluator.evaluatePublic(baseline: base, current: base, observation: obs(.agreed("198.51.100.7")), settings: settings, isRecheck: false)
        guard case .trigger(let d) = r else { Issue.record("expected trigger, got \(r)"); return }
        #expect(d.eventType == .publicIPChanged)
        #expect(d.previousPublicIP == "203.0.113.10")
    }

    @Test func singleAnswerChangeTriggersFailClosed() {
        let r = TriggerEvaluator.evaluatePublic(baseline: base, current: base, observation: obs(.single("198.51.100.7")), settings: settings, isRecheck: false)
        guard case .trigger = r else { Issue.record("expected trigger, got \(r)"); return }
    }

    @Test func conflictAsksForRecheckThenFires() {
        let o = obs(.conflicting(["203.0.113.10", "198.51.100.7"]))
        #expect(TriggerEvaluator.evaluatePublic(baseline: base, current: base, observation: o, settings: settings, isRecheck: false) == .recheck)
        let r = TriggerEvaluator.evaluatePublic(baseline: base, current: base, observation: o, settings: settings, isRecheck: true)
        guard case .trigger = r else { Issue.record("expected trigger on recheck, got \(r)"); return }
    }

    @Test func offlineIsNotAChange() {
        #expect(TriggerEvaluator.evaluatePublic(baseline: base, current: base, observation: obs(.unknown), settings: settings, isRecheck: true) == .noChange)
    }

    @Test func trustedRangeDoesNotTrigger() {
        var s = settings
        s.trustedPublicIPs = ["198.51.100.0/24"]
        #expect(TriggerEvaluator.evaluatePublic(baseline: base, current: base, observation: obs(.agreed("198.51.100.7")), settings: s, isRecheck: false) == .noChange)
    }

    @Test func toggleOffDisablesPublicTrigger() {
        var s = settings
        s.triggerOnPublicIPChange = false
        #expect(TriggerEvaluator.evaluatePublic(baseline: base, current: base, observation: obs(.agreed("198.51.100.7")), settings: s, isRecheck: false) == .noChange)
    }

    @Test func ipv6AnswerNeverComparedWithIPv4Baseline() {
        // v1 bug: one service answered IPv6, another IPv4, which looked like a change.
        let r = TriggerEvaluator.evaluatePublic(
            baseline: base, current: base,
            observation: obs(.agreed("203.0.113.10"), .agreed("2a01:4f8::1")),
            settings: settings, isRecheck: false
        )
        #expect(r == .noChange)
    }

    @Test func ipv6PrivacyRotationDoesNotTrigger() {
        let b = makeSnapshot(v4: nil, v6: "2a01:4f8:1:2::aaaa")
        let r = TriggerEvaluator.evaluatePublic(baseline: b, current: b, observation: obs(.unknown, .agreed("2a01:4f8:1:2:dead:beef::1")), settings: settings, isRecheck: false)
        #expect(r == .noChange)
    }

    @Test func ipv6PrefixChangeTriggers() {
        let b = makeSnapshot(v4: nil, v6: "2a01:4f8:1:2::aaaa")
        let r = TriggerEvaluator.evaluatePublic(baseline: b, current: b, observation: obs(.unknown, .agreed("2a01:4f8:9:9::1")), settings: settings, isRecheck: false)
        guard case .trigger = r else { Issue.record("expected trigger, got \(r)"); return }
    }

    @Test func ipv6AppearingOutsideVPNTriggers() {
        let vpnBase = makeSnapshot(v4: "203.0.113.10", egress4: "utun5")
        let current = makeSnapshot(v4: "203.0.113.10", egress4: "utun5", egress6: "en0")
        let r = TriggerEvaluator.evaluatePublic(baseline: vpnBase, current: current, observation: obs(.agreed("203.0.113.10"), .single("2a01:4f8::1")), settings: settings, isRecheck: false)
        guard case .trigger(let d) = r else { Issue.record("expected trigger, got \(r)"); return }
        #expect(d.eventType == .ipv6Leak)
    }

    @Test func ipv6AppearingInsideVPNIsFine() {
        let vpnBase = makeSnapshot(v4: "203.0.113.10", egress4: "utun5")
        let current = makeSnapshot(v4: "203.0.113.10", egress4: "utun5", egress6: "utun5")
        let r = TriggerEvaluator.evaluatePublic(baseline: vpnBase, current: current, observation: obs(.agreed("203.0.113.10"), .single("2a01:4f8::1")), settings: settings, isRecheck: false)
        #expect(r == .noChange)
    }

    // Observed live: NordVPN moved the exit address 187.15.154.116 -> .71 on the same utun5.
    @Test func vpnExitRotationUnderEnforcedLockIsNotALeak() {
        let vpnBase = makeSnapshot(v4: "187.15.154.116", egress4: "utun5")
        let o = obs(.agreed("187.15.154.71"))
        #expect(TriggerEvaluator.evaluatePublic(baseline: vpnBase, current: vpnBase, observation: o, settings: settings, isRecheck: false, tunnelEnforced: true) == .noChange)
        #expect(TriggerEvaluator.evaluatePublic(baseline: vpnBase, current: vpnBase, observation: obs(.conflicting(["187.15.154.116", "187.15.154.71"])), settings: settings, isRecheck: true, tunnelEnforced: true) == .noChange)
    }

    @Test func sameRotationWithoutLockStillTriggers() {
        let vpnBase = makeSnapshot(v4: "187.15.154.116", egress4: "utun5")
        let r = TriggerEvaluator.evaluatePublic(baseline: vpnBase, current: vpnBase, observation: obs(.agreed("187.15.154.71")), settings: settings, isRecheck: false)
        guard case .trigger = r else { Issue.record("expected trigger in reactive mode, got \(r)"); return }
    }

    @Test func ipv6LeakStillFiresUnderEnforcedLock() {
        let vpnBase = makeSnapshot(v4: "203.0.113.10", egress4: "utun5")
        let current = makeSnapshot(v4: "203.0.113.10", egress4: "utun5", egress6: "en0")
        let r = TriggerEvaluator.evaluatePublic(baseline: vpnBase, current: current, observation: obs(.agreed("203.0.113.10"), .single("2a01:4f8::1")), settings: settings, isRecheck: false, tunnelEnforced: true)
        guard case .trigger(let d) = r else { Issue.record("expected trigger, got \(r)"); return }
        #expect(d.eventType == .ipv6Leak)
    }
}
