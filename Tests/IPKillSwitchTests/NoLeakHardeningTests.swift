import Foundation
import Testing
@testable import IPKillSwitch

/// Runs the repository copy of the privileged helper (unprivileged verbs only).
enum HelperScript {
    static var path: String {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/ipkillswitch-pf-helper.sh").path
    }

    static func run(_ args: [String], stdin: String? = nil, env: [String: String] = [:]) -> ProcessRunner.Result {
        if env.isEmpty { return ProcessRunner.run("/bin/bash", [path] + args, stdin: stdin) }
        let assignments = env.map { "\($0.key)=\($0.value)" }
        return ProcessRunner.run("/usr/bin/env", assignments + ["/bin/bash", path] + args, stdin: stdin)
    }

    static func render(_ plan: FirewallLockPlan) throws -> String {
        let res = run(["render"] + (try plan.helperArguments()))
        guard res.exitCode == 0 else { throw NSError(domain: "helper", code: Int(res.exitCode), userInfo: [NSLocalizedDescriptionKey: res.stderr]) }
        return res.stdout
    }
}

@Suite("Public IP consensus")
struct PublicIPConsensusTests {
    @Test func emptyIsUnknown() {
        #expect(PublicIPConsensus.resolve([]) == .unknown)
        #expect(PublicIPConsensus.resolve(["garbage", ""]) == .unknown)
    }

    @Test func singleAndAgreed() {
        #expect(PublicIPConsensus.resolve(["1.2.3.4"]) == .single("1.2.3.4"))
        #expect(PublicIPConsensus.resolve(["1.2.3.4", "1.2.3.4"]) == .agreed("1.2.3.4"))
        #expect(PublicIPConsensus.resolve(["1.2.3.4", "5.6.7.8", "1.2.3.4"]) == .agreed("1.2.3.4"))
        #expect(PublicIPConsensus.isDecisive(["1.2.3.4", "1.2.3.4"]))
        #expect(!PublicIPConsensus.isDecisive(["1.2.3.4"]))
    }

    @Test func disagreementIsConflicting() {
        #expect(PublicIPConsensus.resolve(["1.2.3.4", "5.6.7.8"]) == .conflicting(["1.2.3.4", "5.6.7.8"]))
    }
}

@Suite("Public IP verdict (kill switch decision)")
struct PublicIPVerdictTests {
    private func verdict(_ base: String, _ obs: ConsensusResult, trusted: [String] = [], recheck: Bool = false, enforced: Bool = false) -> PublicIPVerdict {
        PublicIPVerdict.evaluate(baseline: base, observation: obs, trusted: trusted, isRecheck: recheck, tunnelEnforced: enforced)
    }

    @Test func sameIPIsUnchanged() {
        #expect(verdict("203.0.113.10", .agreed("203.0.113.10")) == .unchanged)
    }

    @Test func agreedOrSingleChangeFires() {
        #expect(verdict("203.0.113.10", .agreed("198.51.100.7")) == .changed("198.51.100.7"))
        // One answer alone is enough to fire (fail closed).
        #expect(verdict("203.0.113.10", .single("198.51.100.7")) == .changed("198.51.100.7"))
    }

    @Test func conflictAsksAgainThenFires() {
        let obs = ConsensusResult.conflicting(["203.0.113.10", "198.51.100.7"])
        #expect(verdict("203.0.113.10", obs) == .recheck)
        #expect(verdict("203.0.113.10", obs, recheck: true) == .changed("198.51.100.7"))
    }

    @Test func offlineIsNotAChange() {
        #expect(verdict("203.0.113.10", .unknown, recheck: true) == .unchanged)
    }

    @Test func trustedRangesDoNotFire() {
        #expect(verdict("203.0.113.10", .agreed("198.51.100.7"), trusted: ["198.51.100.0/24"]) == .unchanged)
    }

    @Test func unknownBaselineNeverFires() {
        #expect(verdict("—", .agreed("198.51.100.7")) == .unchanged)
    }

    /// Seen live on NordVPN: the exit moved 187.15.154.116 -> .71 on the same utun5
    /// within minutes. Under a verified Strict VPN-Only lock this is not a leak.
    @Test func vpnExitRotationUnderLockDoesNotFire() {
        #expect(verdict("187.15.154.116", .agreed("187.15.154.71"), enforced: true) == .vpnExitRotated("187.15.154.71"))
        #expect(verdict("187.15.154.116", .conflicting(["187.15.154.116", "187.15.154.71"]), enforced: true) == .vpnExitRotated("187.15.154.71"))
        // Without the lock the same change still fires.
        #expect(verdict("187.15.154.116", .agreed("187.15.154.71")) == .changed("187.15.154.71"))
    }
}

@Suite("Firewall lock plans and helper arguments")
struct FirewallPlanTests {
    @Test func blockPlanArguments() throws {
        let plan = FirewallLockPlan.block(allowLAN: true, blockIPv6: true, persist: true)
        #expect(try plan.helperArguments() == ["--mode", "block", "--allow-lan", "--block-ipv6", "--persist"])
    }

    @Test func strictPlanSortsAndDeduplicates() throws {
        let plan = FirewallLockPlan(mode: .vpn, allowLAN: false, blockIPv6: false, persist: false,
                                    tunnels: ["utun5", "utun5"], endpoints: ["2A01:4F8::1", "187.15.155.152", "187.15.155.152"])
        #expect(try plan.helperArguments() == ["--mode", "vpn", "--tunnel", "utun5", "--endpoint", "187.15.155.152", "--endpoint", "2a01:4f8::1"])
    }

    @Test func rejectsInjectionAndBadTargets() {
        func fails(_ plan: FirewallLockPlan) -> Bool { (try? plan.validate()) == nil }
        #expect(fails(FirewallLockPlan(mode: .vpn, allowLAN: false, blockIPv6: false, persist: false, tunnels: [])))
        #expect(fails(FirewallLockPlan(mode: .vpn, allowLAN: false, blockIPv6: false, persist: false, tunnels: ["en0"])))
        #expect(fails(FirewallLockPlan(mode: .vpn, allowLAN: false, blockIPv6: false, persist: false, tunnels: ["utun1 all"])))
        #expect(fails(FirewallLockPlan(mode: .vpn, allowLAN: false, blockIPv6: false, persist: false, tunnels: ["utun1"], endpoints: ["1.2.3.4 } pass quick all {"])))
        #expect(fails(FirewallLockPlan(mode: .vpn, allowLAN: false, blockIPv6: false, persist: false, tunnels: ["utun1"], endpoints: ["0.0.0.0"])))
        #expect(fails(FirewallLockPlan(mode: .vpn, allowLAN: false, blockIPv6: false, persist: false, tunnels: ["utun1"], endpoints: ["vpn.example.com"])))
        #expect(fails(FirewallLockPlan(mode: .block, allowLAN: false, blockIPv6: false, persist: false, tunnels: ["utun1"])))
    }

    @Test func strictPlanFromEngineDropsUnusableInput() {
        var settings = AppSettings()
        settings.allowLANInFirewall = true
        let plan = KillSwitchEngine.strictVPNOnlyPlan(
            vpnInterfaces: ["utun5", "en0"], endpoints: ["187.15.155.152", "", "127.0.0.1", "not-an-ip"], settings: settings)
        #expect(plan.tunnels == ["utun5"])
        #expect(plan.endpoints == ["187.15.155.152"])
        #expect(plan.allowLAN)
        #expect(plan.persist)
    }

    @Test func helperStatusParses() {
        let s = HelperStatus.parse("helper_version=3\npf_enabled=1\nactive=1\nmode=vpn\npersist=1\nanchors=blocker,threats\n")
        #expect(s == HelperStatus(helperVersion: 3, pfEnabled: true, lockActive: true, mode: "vpn", persist: true, anchors: ["blocker", "threats"]))
        #expect(HelperStatus.parse("anchors=\nactive=0")?.anchors == [])
        #expect(HelperStatus.parse("sudo: a password is required") == nil)
    }

    /// Only public /32 host routes (flags H and G) on a physical interface count;
    /// LAN hosts and tunnel routes never become a VPN server.
    @Test func hostRoutesGiveVPNEndpoints() {
        let netstat = """
        Routing tables

        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            192.168.33.254     UGScg                 en0
        187.15.155.152/32  192.168.33.254     UGSc                  en0
        8.8.4.4            192.168.33.254     UGS                   en0
        198.51.100.9       192.168.33.254     UGHS                  en0
        192.168.33.7       192.168.33.254     UGHS                  en0
        10.8.0.1           10.8.0.2           UGHS                utun5
        """
        #expect(KillSwitchEngine.parseVPNEndpointHostRoutes(netstat) == ["198.51.100.9"])
    }
}

@Suite("Rules from the helper (real pf grammar)")
struct HelperRulesetTests {
    @Test func strictVPNOnlyRulesetOrdersRulesSafely() throws {
        let plan = FirewallLockPlan(mode: .vpn, allowLAN: true, blockIPv6: false, persist: false,
                                    tunnels: ["utun5"], endpoints: ["187.15.155.152"])
        let rules = try HelperScript.render(plan)
        let lines = rules.components(separatedBy: "\n")
        func index(_ needle: String) -> Int { lines.firstIndex { $0.contains(needle) } ?? -1 }
        let endpoint = index("ipkillswitch-endpoint"), anchors = index("com.ipkillswitch.locked/*")
        let tunnel = index("ipkillswitch-tunnel"), dns = index("ipkillswitch-dns"), lan = index("ipkillswitch-lan")
        let last = lines.lastIndex { $0.hasPrefix("block") || $0.hasPrefix("pass") } ?? -1
        #expect(endpoint >= 0 && endpoint < anchors && anchors < tunnel && tunnel < dns && dns < lan)
        #expect(lines[last] == "block drop quick all label \"ipkillswitch\"")
        #expect(!rules.contains("com.ipkillswitch.full"))
    }

    @MainActor @Test func serviceBlockerRulesAreAcceptedByTheHelper() {
        let controller = ServiceBlockerController()
        controller.strictVPNOnlyGuard = true
        let rules = controller.generatePFRules(vpnInterfaces: ["utun5"], allowLAN: true)
        let res = HelperScript.run(["anchor-validate"], stdin: rules)
        #expect(res.exitCode == 0, "helper rejected blocker rules: \(res.stderr)")
        // Under a kill-switch lock only the block rules survive.
        let blockOnly = res.stdout.components(separatedBy: "\n").dropFirst()
        #expect(!blockOnly.contains { $0.hasPrefix("pass") })
    }

    @Test func helperRejectsRedirectsInAnchors() {
        let res = HelperScript.run(["anchor-validate"], stdin: "rdr pass on en0 proto tcp to any port 80 -> 10.0.0.1\n")
        #expect(res.exitCode == 2)
    }

    @Test func hostsOnlyGetSinkholeEntries() throws {
        let hosts = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: hosts) }
        try "127.0.0.1 localhost\n::1 localhost\n".write(to: hosts, atomically: true, encoding: .utf8)
        let ok = HelperScript.run(["hosts-render"], stdin: "ChatGPT.com\n", env: ["IPKS_HOSTS_FILE_FOR_TESTS": hosts.path])
        #expect(ok.exitCode == 0)
        #expect(ok.stdout.contains("0.0.0.0 chatgpt.com\n:: chatgpt.com"))
        #expect(ok.stdout.hasPrefix("127.0.0.1 localhost\n::1 localhost\n"))
        let bad = HelperScript.run(["hosts-render"], stdin: "1.2.3.4 bank.com\n", env: ["IPKS_HOSTS_FILE_FOR_TESTS": hosts.path])
        #expect(bad.exitCode == 2)
    }
}

@Suite("Helper client and settings")
struct HelperClientTests {
    @Test func adminCommandQuotingCannotBreakOut() {
        #expect(FirewallController.shellQuote("a'b") == "'a'\\''b'")
        #expect(FirewallController.shellQuote("/Users/x/گیت هاب/app") == "'/Users/x/گیت هاب/app'")
        #expect(FirewallController.appleScriptEscape("say \"hi\" \\ ok") == "say \\\"hi\\\" \\\\ ok")
    }

    @Test func sudoRefusalIsRecognised() {
        #expect(FirewallController.isSudoRefusal(.init(exitCode: 1, stdout: "", stderr: "sudo: a password is required\n")))
        #expect(!FirewallController.isSudoRefusal(.init(exitCode: 2, stdout: "", stderr: "error: invalid tunnel interface")))
        #expect(!FirewallController.isSudoRefusal(.init(exitCode: 1, stdout: "", stderr: "error: pfctl could not load the ruleset")))
    }

    @Test func processRunnerPassesStdinAndSurvivesEarlyExit() {
        let echo = ProcessRunner.run("/bin/cat", [], stdin: "hello\n")
        #expect(echo.stdout == "hello\n")
        // The child exits without reading stdin: must not crash the app with SIGPIPE.
        let big = String(repeating: "x", count: 1_000_000)
        let early = ProcessRunner.run("/usr/bin/true", [], stdin: big)
        #expect(early.exitCode == 0)
    }

    @Test func newSettingsDecodeWithSafeDefaults() throws {
        let legacy = Data(#"{"schemaVersion": 3, "strictVPNOnlyMode": true}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacy)
        #expect(decoded.persistLockAcrossReboot)
        #expect(decoded.strictVPNServerIPs.isEmpty)
        #expect(decoded.triggerOnVPNDrop)
        #expect(AppSettings().triggerOnVPNDrop)
        // An explicit user choice is kept.
        let explicit = Data(#"{"triggerOnVPNDrop": false, "strictVPNServerIPs": ["203.0.113.10"]}"#.utf8)
        let kept = try JSONDecoder().decode(AppSettings.self, from: explicit)
        #expect(!kept.triggerOnVPNDrop)
        #expect(kept.strictVPNServerIPs == ["203.0.113.10"])
    }
}
