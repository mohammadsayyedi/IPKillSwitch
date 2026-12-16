import Foundation
import Testing
@testable import IPKillSwitch

@Suite("VPN Disconnect & Sub-Second Kill Switch Tests")
struct VPNDisconnectTests {

    @Test("Detects active full-tunnel VPN from IPv4 default route")
    func testFullTunnelVPNRoute() {
        let netstat = """
        Routing tables

        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            100.92.167.142     UGScg               utun5
        default            192.168.33.254     UGScIg                en0
        """
        let parsed = VPNRouteAnalyzer.parseIPv4RoutingTable(netstat)
        #expect(parsed.defaultInterface == "utun5")
        #expect(parsed.splitTunnelInterfaces.isEmpty)

        let snapshot = VPNRouteSnapshot(
            vpnInterfaces: ["utun5"],
            defaultRouteInterface: parsed.defaultInterface,
            splitTunnelInterfaces: parsed.splitTunnelInterfaces
        )
        #expect(snapshot.hasActiveRoutedVPN)
        #expect(snapshot.activeRoutedVPNInterface == "utun5")
    }

    @Test("Detects VPN disconnect when default route reverts to en0 despite stale utun")
    func testStaleUTUNWhenDefaultRouteRevertsToEn0() {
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
            vpnInterfaces: ["utun5"],
            defaultRouteInterface: parsed.defaultInterface,
            splitTunnelInterfaces: parsed.splitTunnelInterfaces
        )
        #expect(!snapshot.hasActiveRoutedVPN)
        #expect(snapshot.activeRoutedVPNInterface == nil)

        #expect(VPNRouteAnalyzer.didVPNRouteDrop(
            baselineVPNActive: true,
            baselineActiveVPNInterface: "utun5",
            current: snapshot
        ))
    }

    @Test("Detects split-default 0/1 + 128.0/1 VPN routing")
    func testSplitDefaultVPNRoute() {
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
            vpnInterfaces: ["utun3"],
            defaultRouteInterface: parsed.defaultInterface,
            splitTunnelInterfaces: parsed.splitTunnelInterfaces
        )
        #expect(snapshot.hasActiveRoutedVPN)
        #expect(snapshot.activeRoutedVPNInterface == "utun3")
        #expect(!VPNRouteAnalyzer.didVPNRouteDrop(
            baselineVPNActive: true,
            baselineActiveVPNInterface: "utun3",
            current: snapshot
        ))
    }

    @Test("Detects drop when armed baseline VPN interface disappears even if another utun exists")
    func testSpecificBaselineVPNInterfaceDropped() {
        let snapshot = VPNRouteSnapshot(
            vpnInterfaces: ["utun5"],
            defaultRouteInterface: "utun5"
        )
        #expect(VPNRouteAnalyzer.didVPNRouteDrop(
            baselineVPNActive: true,
            baselineActiveVPNInterface: "utun4",
            current: snapshot
        ))
    }

    @Test("Does not false-trigger when baseline had no active VPN")
    func testNoTriggerWhenBaselineHadNoVPN() {
        let snapshot = VPNRouteSnapshot(vpnInterfaces: [], defaultRouteInterface: "en0")
        #expect(!VPNRouteAnalyzer.didVPNRouteDrop(
            baselineVPNActive: false,
            baselineActiveVPNInterface: nil,
            current: snapshot
        ))
    }

    @Test("Validates KillSwitchEngine PF block rules with live macOS pfctl -n")
    func testLivePFCTLValidationOfEmergencyBlockRules() throws {
        let path = "/tmp/ipkillswitch_v33_test_\(UUID().uuidString).pf.conf"
        defer { try? FileManager.default.removeItem(atPath: path) }

        let rules = KillSwitchEngine.generateBlockRules(allowLAN: true, blockIPv6: true)
        try rules.write(toFile: path, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/sbin/pfctl")
        proc.arguments = ["-n", "-f", path]
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()

        let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(proc.terminationStatus == 0, "pfctl -n failed: \(stderr)")
    }

    @Test("Sub-second detection budget: SCDynamicStore lookup < 50ms and full fast snapshot < 500ms")
    func testSubSecondDetectionBudget() {
        let scStart = CFAbsoluteTimeGetCurrent()
        _ = VPNRouteAnalyzer.readPrimaryIPv4Interface()
        let scMs = (CFAbsoluteTimeGetCurrent() - scStart) * 1000.0
        #expect(scMs < 50.0, "SCDynamicStore lookup took \(Int(scMs)) ms")

        let snapStart = CFAbsoluteTimeGetCurrent()
        let snapshot = VPNRouteAnalyzer.captureFastSnapshot()
        _ = VPNRouteAnalyzer.didVPNRouteDrop(
            baselineVPNActive: true,
            baselineActiveVPNInterface: snapshot.activeRoutedVPNInterface,
            current: snapshot
        )
        let snapMs = (CFAbsoluteTimeGetCurrent() - snapStart) * 1000.0
        #expect(snapMs < 500.0, "Fast VPN snapshot took \(Int(snapMs)) ms (expected < 500ms)")
    }
}
