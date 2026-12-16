import Foundation
import Testing
@testable import IPKillSwitch

@Suite("IPKillSwitch Core Tests")
struct IPKillSwitchTests {

    // MARK: - FirewallManager Rule Generation & Validation

    @Test("Validates IPv4 and IPv6 strictly and rejects injection strings")
    func testIPValidation() {
        #expect(FirewallManager.isValidIP("1.1.1.1"))
        #expect(FirewallManager.isValidIP("192.168.1.10"))
        #expect(FirewallManager.isValidIP("2606:4700:4700::1111"))
        #expect(FirewallManager.isValidIP("  8.8.8.8  "))
        #expect(!FirewallManager.isValidIP(""))
        #expect(!FirewallManager.isValidIP("not-an-ip"))
        #expect(!FirewallManager.isValidIP("1.1.1.1; rm -rf /"))
        #expect(!FirewallManager.isValidIP("999.999.999.999"))
    }

    @Test("Generates valid PF anchor rules when Kill Switch is active without set skip")
    func testGenerateRulesKillSwitchActiveNoSetSkip() throws {
        let rules = FirewallManager.generateRules(
            killSwitchActive: true,
            allowLAN: true,
            allowedVPNEndpointIP: "198.51.100.5",
            blockedIPs: ["203.0.113.99", "invalid-ip"]
        )

        // Anchor files must NEVER contain `set skip` (invalid inside PF anchors)
        #expect(!rules.contains("set skip"))
        #expect(rules.contains("pass quick on lo0 all"))
        #expect(rules.contains("block drop out quick to 203.0.113.99"))
        #expect(rules.contains("block drop in quick from 203.0.113.99"))
        #expect(!rules.contains("invalid-ip"))
        #expect(rules.contains("pass out quick to 192.168.0.0/16"))
        #expect(rules.contains("pass out quick to 198.51.100.5"))
        #expect(rules.contains("block drop out quick all"))

        // Ensure allow exceptions appear BEFORE the catch-all `block drop out quick all`
        let lanIdx = try #require(rules.range(of: "pass out quick to 192.168.0.0/16")).lowerBound
        let endpointIdx = try #require(rules.range(of: "pass out quick to 198.51.100.5")).lowerBound
        let blockAllIdx = try #require(rules.range(of: "block drop out quick all")).lowerBound
        #expect(lanIdx < blockAllIdx)
        #expect(endpointIdx < blockAllIdx)
    }

    @Test("Generates rules without catch-all block when Kill Switch is inactive")
    func testGenerateRulesKillSwitchInactive() {
        let rules = FirewallManager.generateRules(
            killSwitchActive: false,
            allowLAN: true,
            allowedVPNEndpointIP: "198.51.100.5",
            blockedIPs: ["198.51.100.66"]
        )

        #expect(rules.contains("pass quick on lo0 all"))
        #expect(rules.contains("block drop out quick to 198.51.100.66"))
        #expect(!rules.contains("block drop out quick all"))
    }

    @Test("Generates main PF wrapper config attaching com.ipkillswitch anchor idempotently")
    func testGenerateMainConfigAttachesAnchor() {
        let stockPF = """
        scrub-anchor "com.apple/*"
        anchor "com.apple/*"
        load anchor "com.apple" from "/etc/pf.anchors/com.apple"
        """
        let mainConf = FirewallManager.generateMainConfig(
            basePFConf: stockPF,
            anchorFilePath: "/tmp/ipkillswitch.pf.conf"
        )

        #expect(mainConf.contains("anchor \"com.apple/*\""))
        #expect(mainConf.contains("anchor \"com.ipkillswitch\""))
        #expect(mainConf.contains("load anchor \"com.ipkillswitch\" from \"/tmp/ipkillswitch.pf.conf\""))

        // Idempotent: calling again should produce identical output without duplicating anchor lines
        let secondPass = FirewallManager.generateMainConfig(
            basePFConf: mainConf,
            anchorFilePath: "/tmp/ipkillswitch.pf.conf"
        )
        #expect(secondPass == mainConf)
    }

    @Test("Validates generated anchor and main wrapper rules live with macOS pfctl -n")
    func testLivePFCTLValidationOfGeneratedRulesAndMainConfig() async throws {
        let anchorPath = "/tmp/ipkillswitch_test_anchor_\(UUID().uuidString).pf.conf"
        let mainPath = "/tmp/ipkillswitch_test_main_\(UUID().uuidString).pf.conf"
        defer {
            try? FileManager.default.removeItem(atPath: anchorPath)
            try? FileManager.default.removeItem(atPath: mainPath)
        }

        let anchorRules = FirewallManager.generateRules(
            killSwitchActive: true,
            allowLAN: true,
            allowedVPNEndpointIP: "198.51.100.5",
            blockedIPs: ["203.0.113.42", "2001:db8::1"]
        )
        try anchorRules.write(toFile: anchorPath, atomically: true, encoding: .utf8)

        let basePF = (try? String(contentsOfFile: "/etc/pf.conf", encoding: .utf8)) ?? ""
        let mainConfig = FirewallManager.generateMainConfig(basePFConf: basePF, anchorFilePath: anchorPath)
        try mainConfig.write(toFile: mainPath, atomically: true, encoding: .utf8)

        // Validate anchor rules syntax directly with macOS pfctl -n
        let anchorCheck = await ShellRunner.run("/sbin/pfctl", arguments: ["-n", "-f", anchorPath], timeout: 5.0)
        #expect(anchorCheck.exitCode == 0, "Anchor PF syntax error: \(anchorCheck.stderr)")

        // Validate full main wrapper config syntax with macOS pfctl -n
        let mainCheck = await ShellRunner.run("/sbin/pfctl", arguments: ["-n", "-f", mainPath], timeout: 5.0)
        #expect(mainCheck.exitCode == 0, "Main wrapper PF syntax error: \(mainCheck.stderr)")
    }

    // MARK: - VPN Routing Table Parsing

    @Test("Detects active full-tunnel VPN from default route")
    func testParseRoutingTableFullTunnelVPN() {
        let netstat = """
        Routing tables

        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            100.92.167.142     UGScg               utun5
        default            192.168.33.254     UGScIg                en0
        127.0.0.1          127.0.0.1          UH                    lo0
        """
        let parsed = VPNRouteAnalyzer.parseIPv4RoutingTable(netstat)
        #expect(parsed.defaultInterface == "utun5")
        #expect(parsed.splitTunnelInterfaces.isEmpty)

        let snapshot = VPNRouteSnapshot(
            vpnInterfaces: [VPNInterfaceInfo(id: "utun5", name: "utun5", address: "100.92.167.142")],
            defaultRouteInterface: parsed.defaultInterface,
            splitTunnelInterfaces: parsed.splitTunnelInterfaces
        )
        #expect(snapshot.hasActiveRoutedVPN)
        #expect(snapshot.activeRoutedVPNInterface == "utun5")
    }

    @Test("Detects VPN disconnect when default route reverts to en0 despite stale utun")
    func testParseRoutingTableStaleTunnelWhenVPNDisconnected() {
        let netstat = """
        Routing tables

        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            192.168.33.254     UGScg                 en0
        100.92.167.142     100.92.167.142     UHr                 utun5
        """
        let parsed = VPNRouteAnalyzer.parseIPv4RoutingTable(netstat)
        #expect(parsed.defaultInterface == "en0")

        let snapshot = VPNRouteSnapshot(
            vpnInterfaces: [VPNInterfaceInfo(id: "utun5", name: "utun5", address: "100.92.167.142")],
            defaultRouteInterface: parsed.defaultInterface,
            splitTunnelInterfaces: parsed.splitTunnelInterfaces
        )
        #expect(!snapshot.hasActiveRoutedVPN)
        #expect(snapshot.activeRoutedVPNInterface == nil)
    }

    @Test("Detects split-default 0/1 + 128.0/1 VPN routing")
    func testParseRoutingTableSplitDefaultVPN() {
        let netstat = """
        Routing tables

        Internet:
        Destination        Gateway            Flags               Netif Expire
        0/1                10.8.0.1           UGSc                utun3
        default            192.168.1.1        UGScg                 en0
        128.0/1            10.8.0.1           UGSc                utun3
        """
        let parsed = VPNRouteAnalyzer.parseIPv4RoutingTable(netstat)
        #expect(parsed.defaultInterface == "en0")
        #expect(parsed.splitTunnelInterfaces == ["utun3"])

        let snapshot = VPNRouteSnapshot(
            vpnInterfaces: [VPNInterfaceInfo(id: "utun3", name: "utun3", address: "10.8.0.2")],
            defaultRouteInterface: parsed.defaultInterface,
            splitTunnelInterfaces: parsed.splitTunnelInterfaces
        )
        #expect(snapshot.hasActiveRoutedVPN)
        #expect(snapshot.activeRoutedVPNInterface == "utun3")
    }

    // MARK: - AutoKillSwitchEvaluator Decisions

    @Test("Auto-triggers Kill Switch immediately when VPN drops")
    func testAutoKillSwitchTriggersOnVPNDrop() {
        let droppedSnapshot = VPNRouteSnapshot(vpnInterfaces: [], defaultRouteInterface: "en0")
        let decision = AutoKillSwitchEvaluator.evaluate(
            autoProtectEnabled: true,
            killSwitchActive: false,
            requireActiveVPN: true,
            routeSnapshot: droppedSnapshot,
            trustedPublicIP: "",
            verifiedPublicIP: nil
        )
        if case .trigger(let reason) = decision {
            #expect(reason.contains("VPN tunnel dropped"))
        } else {
            Issue.record("Expected kill switch to trigger on VPN drop")
        }
    }

    @Test("Auto-triggers Kill Switch when default route reverts to en0 even with stale utun")
    func testAutoKillSwitchTriggersOnStaleUTUNWithoutRoute() {
        let staleSnapshot = VPNRouteSnapshot(
            vpnInterfaces: [VPNInterfaceInfo(id: "utun5", name: "utun5", address: "100.92.167.142")],
            defaultRouteInterface: "en0"
        )
        let decision = AutoKillSwitchEvaluator.evaluate(
            autoProtectEnabled: true,
            killSwitchActive: false,
            requireActiveVPN: true,
            routeSnapshot: staleSnapshot,
            trustedPublicIP: "",
            verifiedPublicIP: nil
        )
        if case .trigger(let reason) = decision {
            #expect(reason.contains("VPN default route lost"))
            #expect(reason.contains("en0"))
        } else {
            Issue.record("Expected kill switch to trigger when default route reverted to en0 despite stale utun5")
        }
    }

    @Test("Does not trigger when VPN is actively routed and trusted IP matches")
    func testAutoKillSwitchDoesNotTriggerWhenVPNRoutedAndIPMatches() {
        let activeSnapshot = VPNRouteSnapshot(
            vpnInterfaces: [VPNInterfaceInfo(id: "utun5", name: "utun5", address: "100.92.167.142")],
            defaultRouteInterface: "utun5"
        )
        let decision = AutoKillSwitchEvaluator.evaluate(
            autoProtectEnabled: true,
            killSwitchActive: false,
            requireActiveVPN: true,
            routeSnapshot: activeSnapshot,
            trustedPublicIP: "203.0.113.10",
            verifiedPublicIP: "203.0.113.10"
        )
        #expect(decision == .noAction)
    }

    @Test("Auto-triggers Kill Switch on public IP mismatch")
    func testAutoKillSwitchTriggersOnPublicIPLeak() {
        let activeSnapshot = VPNRouteSnapshot(
            vpnInterfaces: [VPNInterfaceInfo(id: "utun5", name: "utun5", address: "100.92.167.142")],
            defaultRouteInterface: "utun5"
        )
        let decision = AutoKillSwitchEvaluator.evaluate(
            autoProtectEnabled: true,
            killSwitchActive: false,
            requireActiveVPN: true,
            routeSnapshot: activeSnapshot,
            trustedPublicIP: "203.0.113.10",
            verifiedPublicIP: "198.51.100.99"
        )
        if case .trigger(let reason) = decision {
            #expect(reason.contains("does not match trusted IP"))
        } else {
            Issue.record("Expected kill switch to trigger on public IP mismatch")
        }
    }

    @Test("Does not trigger when Auto-Protect is disabled or Kill Switch is already active")
    func testAutoKillSwitchDisabledOrAlreadyActiveDoesNothing() {
        let droppedSnapshot = VPNRouteSnapshot(vpnInterfaces: [], defaultRouteInterface: "en0")
        #expect(
            AutoKillSwitchEvaluator.evaluate(
                autoProtectEnabled: false,
                killSwitchActive: false,
                requireActiveVPN: true,
                routeSnapshot: droppedSnapshot,
                trustedPublicIP: "",
                verifiedPublicIP: nil
            ) == .noAction
        )
        #expect(
            AutoKillSwitchEvaluator.evaluate(
                autoProtectEnabled: true,
                killSwitchActive: true,
                requireActiveVPN: true,
                routeSnapshot: droppedSnapshot,
                trustedPublicIP: "",
                verifiedPublicIP: nil
            ) == .noAction
        )
    }

    // MARK: - Live Snapshot & Version

    @Test("Live system routing snapshot runs cleanly")
    func testLiveCaptureSnapshot() async {
        let snapshot = await VPNRouteAnalyzer.captureSnapshot()
        #expect(snapshot.defaultRouteInterface != nil)
    }

    @Test("Sub-second reaction budget: snapshot + evaluation + PF rule write completes in < 500ms")
    func testSubSecondDetectionAndRuleGenerationLatency() async throws {
        let start = CFAbsoluteTimeGetCurrent()
        let snapshot = await VPNRouteAnalyzer.captureSnapshot()
        _ = AutoKillSwitchEvaluator.evaluate(
            autoProtectEnabled: true,
            killSwitchActive: false,
            requireActiveVPN: true,
            routeSnapshot: snapshot,
            trustedPublicIP: "",
            verifiedPublicIP: nil
        )
        let rules = FirewallManager.generateRules(
            killSwitchActive: true,
            allowLAN: true,
            allowedVPNEndpointIP: "",
            blockedIPs: []
        )
        let tmpPath = "/tmp/ipkillswitch_latency_test_\(UUID().uuidString).pf.conf"
        defer { try? FileManager.default.removeItem(atPath: tmpPath) }
        try rules.write(toFile: tmpPath, atomically: true, encoding: .utf8)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        #expect(elapsedMs < 500.0, "Detection + rule generation took \(Int(elapsedMs)) ms (expected < 500ms)")
    }

    @Test("SCDynamicStore primary interface lookup completes in < 50ms")
    func testSCDynamicStoreLookupLatency() {
        let start = CFAbsoluteTimeGetCurrent()
        _ = VPNRouteAnalyzer.readPrimaryIPv4Interface()
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        #expect(elapsedMs < 50.0, "SCDynamicStore lookup took \(Int(elapsedMs)) ms (expected < 50ms)")
    }

    @Test("App version is bumped to 1.2.0 (build 3)")
    func testAppVersionBumped() {
        #expect(AppVersion.current == "1.2.0")
        #expect(AppVersion.build == "3")
    }
}
