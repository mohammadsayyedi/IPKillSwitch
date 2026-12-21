import Testing
import Foundation
@testable import IPKillSwitchCore

@Suite("Firewall plan")
struct FirewallPlanTests {
    @Test func blockArguments() throws {
        #expect(try FirewallLockPlan.block(allowLAN: true, persist: true).helperArguments() == ["--mode", "block", "--allow-lan", "--persist"])
        #expect(try FirewallLockPlan.block(allowLAN: false, persist: false).helperArguments() == ["--mode", "block"])
    }

    @Test func vpnArgumentsAreSortedAndDeduplicated() throws {
        let plan = FirewallLockPlan(mode: .vpn, allowLAN: false, persist: false,
                                    tunnels: ["utun5", "utun3", "utun5"],
                                    endpoints: ["187.15.155.152", "2A01:4F8::1", "187.15.155.152"])
        #expect(try plan.helperArguments() == [
            "--mode", "vpn",
            "--tunnel", "utun3", "--tunnel", "utun5",
            "--endpoint", "187.15.155.152", "--endpoint", "2a01:4f8::1"
        ])
    }

    @Test func vpnWithoutEndpointIsRejected() {
        let plan = FirewallLockPlan(mode: .vpn, allowLAN: true, persist: false, tunnels: ["utun3"], endpoints: [])
        #expect(throws: FirewallPlanError.missingEndpoint) { try plan.helperArguments() }
    }

    @Test func blockWithTargetsIsRejected() {
        let plan = FirewallLockPlan(mode: .block, allowLAN: true, persist: false, tunnels: ["utun3"])
        #expect(throws: FirewallPlanError.unexpectedTargets) { try plan.helperArguments() }
    }

    @Test(arguments: ["utun0; pfctl -d", "en0", "utun0 }", "../../x", "utun", ""])
    func injectionInTunnelIsRejected(tunnel: String) {
        let plan = FirewallLockPlan(mode: .vpn, allowLAN: false, persist: false, tunnels: [tunnel], endpoints: ["1.2.3.4"])
        #expect(throws: FirewallPlanError.self) { try plan.helperArguments() }
    }

    @Test(arguments: ["1.2.3.4 } pass all", "0.0.0.0", "::", "127.0.0.1", "vpn.example.com", "1.2.3.4/0", "$(reboot)"])
    func injectionInEndpointIsRejected(endpoint: String) {
        let plan = FirewallLockPlan(mode: .vpn, allowLAN: false, persist: false, tunnels: ["utun1"], endpoints: [endpoint])
        #expect(throws: FirewallPlanError.self) { try plan.helperArguments() }
    }

    @Test func limitsAreEnforced() {
        let endpoints = (1...33).map { "198.51.100.\($0)" }
        let plan = FirewallLockPlan(mode: .vpn, allowLAN: false, persist: false, endpoints: endpoints)
        #expect(throws: FirewallPlanError.tooManyEndpoints) { try plan.helperArguments() }
    }

    @Test func parsesHelperStatus() {
        let s = HelperStatus.parse("helper_version=2\npf_enabled=1\nactive=1\nmode=vpn\npersist=0\n")
        #expect(s == HelperStatus(helperVersion: 2, pfEnabled: true, lockActive: true, mode: "vpn", persist: false))
        #expect(HelperStatus.parse("sudo: a password is required") == nil)
    }
}

@Suite("netstat parser")
struct NetstatParserTests {
    // Real `netstat -anv` lines (macOS 27) with a NordVPN tunnel up.
    let sample = """
    Active Internet connections (including servers)
    Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)          rxbytes      txbytes  rhiwat  shiwat          process:pid    state  options           gencnt    flags   flags1 usecnt rtncnt fltrs
    tcp4       0      0  100.92.167.142.59464   142.251.157.7.443      ESTABLISHED        14168         1792  131072  131328 com.nordvpn.maco:545    00182 00000000 000000000011ddd0 00000001 04000900      2      0 000000
    tcp4       0      0  100.92.167.142.60641   142.251.157.7.443      CLOSED              3766            0  131072  131072 Google Chrome He:45317  00102 00000008 000000000011ddc5 20800000 00000900      2      0 00000c
    tcp4       0      0  192.168.33.91.55253    187.15.155.152.993     ESTABLISHED        19846         4110  131072 4194304 com.nordvpn.maco:44280  00182 00000000 00000000000b904f 20000081 04000900      3      0 000004
    tcp4       0      0  192.168.33.91.55300    192.168.33.254.80      ESTABLISHED          100          100  131072  131072 curl:999               00182 00000000 00000000000b904f 20000081 04000900      3      0 000004
    tcp4       0      0  *.22                   *.*                    LISTEN                 0            0  131072  131072 launchd:1              00180 00000006 0000000000000001 00000000 00000800      1      0 000000
    udp4       0      0  100.92.167.142.51027   91.189.91.157.123                           128           48  786896    9216          limactl:1041   00102 00000020 000000000011da36 20000000 04200900      2      0 000002
    udp4       0      0  192.168.33.91.60000    203.0.113.50.51820                          999          999  786896    9216     Some Helper App:77   00102 00000020 000000000011da36 20000000 04200900      2      0 000002
    """

    @Test func parsesTCPAndUDPLines() {
        let records = NetstatParser.parse(sample)
        #expect(records.count == 6)  // the LISTEN line has wildcard addresses and is skipped
        let chrome = records.first { $0.pid == 45317 }
        #expect(chrome?.processName == "Google Chrome He")
        #expect(chrome?.state == "CLOSED")
        let udp = records.first { $0.pid == 1041 }
        #expect(udp?.proto == "udp4")
        #expect(udp?.state == nil)
        #expect(udp?.remoteAddress == "91.189.91.157")
        #expect(udp?.remotePort == 123)
    }

    @Test func splitsAddresses() {
        #expect(NetstatParser.splitAddress("192.168.1.5.443")! == ("192.168.1.5", 443))
        #expect(NetstatParser.splitAddress("2a01:4f8::1.443")! == ("2a01:4f8::1", 443))
        #expect(NetstatParser.splitAddress("fe80::1%en0.5353")! == ("fe80::1", 5353))
        #expect(NetstatParser.splitAddress("*.*") == nil)
        #expect(NetstatParser.splitAddress("*.53") == nil)
    }

    @Test func findsVPNServerCandidatesOnPhysicalInterface() {
        let candidates = NetstatParser.endpointCandidates(records: NetstatParser.parse(sample), physicalIPs: ["192.168.33.91"])
        #expect(candidates.map(\.address) == ["187.15.155.152", "203.0.113.50"])
        #expect(candidates.first?.looksLikeVPN == true)   // com.nordvpn...
        #expect(candidates.last?.looksLikeVPN == false)
    }
}

@Suite("Settings and archive compatibility")
struct CompatibilityTests {
    @Test func v1SettingsMigrateToSafeDefaults() throws {
        // Exactly what v1.1.0 wrote (no schemaVersion, VPN drop off).
        let v1 = """
        {"triggerOnPublicIPChange":true,"triggerOnLocalIPChange":false,"triggerOnWiFiChange":true,
         "triggerOnVPNDrop":false,"checkIntervalSeconds":3,"actionBlockFirewall":true,"allowLANInFirewall":false,
         "actionTurnOffWiFi":true,"actionKillApps":true,"actionSoundAndNotification":false,
         "targetApps":[{"name":"Telegram","bundleIdentifier":"ru.keepcoder.Telegram"}],
         "trustedPublicIPs":["1.2.3.4"],"trustedWiFiSSIDs":["Home"],"autoArmOnLaunch":true,
         "hideDockWhenClosed":false,"language":"en"}
        """
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(v1.utf8))
        #expect(s.triggerOnVPNDrop == true)          // migrated
        #expect(s.triggerOnLocalIPChange == false)   // user choice kept
        #expect(s.checkIntervalSeconds == 3)
        #expect(s.allowLANInFirewall == false)
        #expect(s.targetApps.first?.bundleIdentifier == "ru.keepcoder.Telegram")
        #expect(s.trustedWiFiSSIDs == ["Home"])
        #expect(s.language == .english)
        #expect(s.protectionMode == .vpnLock)
        #expect(s.schemaVersion == AppSettings.currentSchemaVersion)
    }

    @Test func v2SettingsKeepUserChoice() throws {
        var s = AppSettings()
        s.triggerOnVPNDrop = false
        s.protectionMode = .reactive
        s.vpnEndpoints = ["187.15.155.152"]
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(back == s)
    }

    @Test func emptySettingsDecodeToDefaults() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        var expected = AppSettings()
        expected.triggerOnVPNDrop = true
        #expect(s == expected)
    }

    @Test func intervalsAreClamped() {
        var s = AppSettings()
        s.checkIntervalSeconds = 0.1
        #expect(s.effectiveArmedInterval == 2)
        #expect(s.effectiveIdleInterval == 30)
    }

    @Test func archiveDecodesV1EntriesAndUnknownEvents() throws {
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","timestamp":"2026-12-01T10:00:00Z","publicIP":"1.2.3.4",
          "localIP":"192.168.1.2","wifiSSID":"Home","interfaceName":"en0","vpnActive":false,
          "eventType":"initial","killSwitchTriggered":false,"actionsTaken":[]},
         {"timestamp":"2026-12-01T10:00:01Z","publicIP":"1.2.3.4","localIP":"x","wifiSSID":"x","interfaceName":"x",
          "vpnActive":true,"eventType":"somethingFromTheFuture","killSwitchTriggered":true,"actionsTaken":["a"]}]
        """
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let entries = try d.decode([IPArchiveEntry].self, from: Data(json.utf8))
        #expect(entries.count == 2)
        #expect(entries[0].eventType == .initial)
        #expect(entries[0].publicIPv6 == nil)
        #expect(entries[1].eventType == .manualCheck)
    }
}

@Suite("Persistence")
struct PersistenceTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ipks-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("state.json")
    }

    @Test func roundTripsProtectionState() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = JSONFileStore<PersistedProtectionState>(url: url)
        var baseline = NetworkSnapshot()
        baseline.publicIPv4 = "203.0.113.10"
        baseline.egressInterfaceV4 = "utun5"
        // ISO-8601 stores whole seconds; use one so the round trip is exact.
        baseline.timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        let state = PersistedProtectionState(
            state: .armed, mode: .vpnLock, baseline: baseline,
            activePlan: FirewallLockPlan(mode: .vpn, allowLAN: true, persist: true, tunnels: ["utun5"], endpoints: ["187.15.155.152"]),
            lastTriggerReason: nil, firewallBlocked: false, wifiTurnedOff: false,
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        try store.save(state)
        guard case .loaded(let back) = store.load() else {
            Issue.record("expected loaded")
            return
        }
        #expect(back == state)
        #expect(back.baseline?.vpnActive == true)
    }

    @Test func missingFile() {
        let store = JSONFileStore<AppSettings>(url: tempURL())
        guard case .missing = store.load() else {
            Issue.record("expected missing")
            return
        }
    }

    @Test func corruptFileIsQuarantinedNotOverwritten() throws {
        let url = tempURL()
        let dir = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ truncated".utf8).write(to: url)

        let store = JSONFileStore<[IPArchiveEntry]>(url: url)
        guard case .corrupt(let backup?) = store.load() else {
            Issue.record("expected corrupt with backup")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try String(contentsOf: backup, encoding: .utf8) == "{ truncated")
    }

    @Test func csvEscapesQuotesAndFormulas() {
        #expect(ArchiveExporter.escape("say \"hi\"") == "\"say \"\"hi\"\"\"")
        #expect(ArchiveExporter.escape("=HYPERLINK(\"x\")") == "\"'=HYPERLINK(\"\"x\"\")\"")
        #expect(ArchiveExporter.escape("-cmd") == "\"'-cmd\"")
        #expect(ArchiveExporter.escape("1.2.3.4") == "\"1.2.3.4\"")
        let entry = IPArchiveEntry(publicIP: "1.2.3.4", previousPublicIP: nil, localIP: "l", wifiSSID: "W,i", interfaceName: "en0",
                                   vpnActive: true, isp: nil, location: nil, eventType: .armed, killSwitchTriggered: false,
                                   actionsTaken: ["a", "b"], note: nil)
        let lines = ArchiveExporter.csv([entry]).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0] == Substring(ArchiveExporter.csvHeader))
        #expect(lines[1].contains("\"W,i\""))
        #expect(lines[1].contains("\"a; b\""))
    }
}
