import Foundation
import Testing
@testable import IPKillSwitch

@Suite("Killed Apps Auto-Reopen & AI Agents + Company IP Auto-Update Tests")
struct KillSwitchAndBlockerTests {

    // MARK: - 1. Killed Apps Must Not Auto-Reopen on Internet Reconnect

    @Test("Default AppSettings disables relaunching killed apps on restore")
    func testDefaultSettingsDisableAutoReopen() {
        let settings = AppSettings()
        #expect(settings.schemaVersion == 3)
        #expect(settings.relaunchKilledAppsOnRestore == false)
    }

    @Test("Legacy schemaVersion 2 settings with relaunchKilledAppsOnRestore=true migrate to false")
    func testLegacySettingsMigrationDisablesAutoReopen() throws {
        let legacyJSON = """
        {
            "schemaVersion": 2,
            "relaunchKilledAppsOnRestore": true,
            "smartAutoRestore": true
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        #expect(decoded.schemaVersion == 3)
        #expect(decoded.relaunchKilledAppsOnRestore == false)
        #expect(decoded.smartAutoRestore == true)
    }

    @Test("SchemaVersion 3 preserves explicit user opt-in for manual restore relaunch")
    func testV3PreservesExplicitOptIn() throws {
        let v3JSON = """
        {
            "schemaVersion": 3,
            "relaunchKilledAppsOnRestore": true
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(AppSettings.self, from: v3JSON)
        #expect(decoded.schemaVersion == 3)
        #expect(decoded.relaunchKilledAppsOnRestore == true)
    }

    @Test("Auto-restore never relaunches killed apps even if manual relaunch toggle is enabled")
    func testAutoRestoreNeverReopensKilledApps() {
        #expect(AppCoordinator.shouldRelaunchKilledApps(relaunchSettingEnabled: false, isAutoRestore: false) == false)
        #expect(AppCoordinator.shouldRelaunchKilledApps(relaunchSettingEnabled: false, isAutoRestore: true) == false)
        #expect(AppCoordinator.shouldRelaunchKilledApps(relaunchSettingEnabled: true, isAutoRestore: true) == false)
        #expect(AppCoordinator.shouldRelaunchKilledApps(relaunchSettingEnabled: true, isAutoRestore: false) == true)
    }

    // MARK: - 2. AI Agents Catalog Coverage & Validation

    @Test("AI Agents category and profiles are included in ServiceBlockCatalog")
    func testAIAgentsCatalogCoverage() {
        let agents = ServiceBlockCatalog.aiAgentProfiles
        #expect(agents.count >= 5)

        let allAgentDomains = Set(agents.flatMap { $0.domains })
        for expected in [
            "devin.ai", "manus.im", "code.claude.com", "codex.openai.com",
            "cline.bot", "replit.com", "lovable.dev", "v0.dev",
            "bolt.new", "smith.langchain.com", "crewai.com", "e2b.dev"
        ] {
            #expect(allAgentDomains.contains(expected), "Missing AI agent domain: \(expected)")
        }

        for profile in ServiceBlockCatalog.allProfiles {
            for domain in profile.domains {
                #expect(HostsBlockerHelper.isValidDomain(domain), "Invalid domain in \(profile.id): \(domain)")
            }
            for cidr in profile.cidrRanges {
                #expect(CompanyIPFeedParser.isSafePublicCIDR(cidr), "Unsafe or invalid CIDR in \(profile.id): \(cidr)")
            }
        }
    }

    // MARK: - 3. Automatic Company IP Feed Parser & Safety Filtering

    @Test("Parses Google/OpenAI/Perplexity/Mistral prefixes JSON and filters unsafe ranges")
    func testParseStandardPrefixesJSON() {
        let json = """
        {
          "prefixes": [
            {"ipv4Prefix": "20.171.207.0/24"},
            {"ipv6Prefix": "2607:f8b0::/32"},
            {"ipv4Prefix": "0.0.0.0/0"},
            {"ipv4Prefix": "10.0.0.0/8"},
            {"ipv4Prefix": "192.168.1.0/24"},
            {"ipv4Prefix": "1.0.0.0/4"},
            {"ipv6Prefix": "::/0"}
          ]
        }
        """.data(using: .utf8)!

        let parsed = CompanyIPFeedParser.extractSafePublicCIDRs(
            from: json,
            sourceURL: "https://openai.com/gptbot.json"
        )
        #expect(parsed == ["20.171.207.0/24", "2607:f8b0::/32"])
    }

    @Test("Parses RIPEstat ASN announced-prefixes JSON")
    func testParseRIPEstatJSON() {
        let json = """
        {
          "data": {
            "prefixes": [
              {"prefix": "160.79.104.0/21"},
              {"prefix": "153.61.208.0/20"},
              {"prefix": "2607:6bc0::/48"},
              {"prefix": "127.0.0.0/8"}
            ]
          }
        }
        """.data(using: .utf8)!

        let parsed = CompanyIPFeedParser.extractSafePublicCIDRs(
            from: json,
            sourceURL: "https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS399358"
        )
        #expect(parsed == ["153.61.208.0/20", "160.79.104.0/21", "2607:6bc0::/48"])
    }

    @Test("Parses GitHub Meta JSON and extracts only copilot IP ranges")
    func testParseGitHubMetaCopilotOnly() {
        let json = """
        {
          "web": ["140.82.112.0/20"],
          "git": ["192.30.252.0/22"],
          "copilot": ["140.82.112.10/32", "20.125.0.0/16"]
        }
        """.data(using: .utf8)!

        let parsed = CompanyIPFeedParser.extractSafePublicCIDRs(
            from: json,
            sourceURL: "https://api.github.com/meta"
        )
        #expect(parsed == ["140.82.112.10/32", "20.125.0.0/16"])
    }

    @Test("ServiceBlockerController merges dynamic company IPs and generates valid pfctl rules")
    @MainActor
    func testDynamicCompanyIPsAndPFValidation() throws {
        let controller = ServiceBlockerController()
        let savedBlocked = controller.blockedServiceIDs
        let savedDynamic = controller.dynamicCIDRsByProfile
        let savedAutoUpdate = controller.autoUpdateCompanyIPs
        let savedLastUpdate = controller.lastIPFeedUpdate
        defer {
            controller.blockedServiceIDs = savedBlocked
            controller.dynamicCIDRsByProfile = savedDynamic
            controller.autoUpdateCompanyIPs = savedAutoUpdate
            controller.lastIPFeedUpdate = savedLastUpdate
        }

        controller.blockedServiceIDs = ["ai_agents_web_crawlers", "ai_agents_autonomous", "anthropic_claude"]
        controller.dynamicCIDRsByProfile["ai_agents_web_crawlers"] = ["20.171.207.0/24", "52.230.152.0/24"]

        let webCrawlerProfile = try #require(ServiceBlockCatalog.profile(id: "ai_agents_web_crawlers"))
        #expect(controller.effectiveCIDRs(for: webCrawlerProfile).contains("20.171.207.0/24"))
        #expect(controller.dynamicOnlyCIDRCount(for: webCrawlerProfile) == 2)
        #expect(controller.activeBlockedCIDRs.contains("20.171.207.0/24"))
        #expect(controller.activeBlockedCIDRs.contains("160.79.104.0/21"))
        #expect(controller.activeBlockedDomains.contains("devin.ai"))

        // Auto-update schedule check
        controller.autoUpdateCompanyIPs = true
        controller.lastIPFeedUpdate = nil
        #expect(controller.shouldAutoUpdateIPFeeds() == true)
        controller.lastIPFeedUpdate = Date()
        #expect(controller.shouldAutoUpdateIPFeeds(intervalHours: 24) == false)
        controller.lastIPFeedUpdate = Date().addingTimeInterval(-25 * 3600)
        #expect(controller.shouldAutoUpdateIPFeeds(intervalHours: 24) == true)

        // Validate generated pf rules with real macOS pfctl -n
        let rules = controller.generatePFRules(vpnInterfaces: ["utun5"], allowLAN: true)
        #expect(rules.contains("20.171.207.0/24"))
        #expect(rules.contains("160.79.104.0/21"))

        let path = "/tmp/ipkillswitch_blocker_test_\(UUID().uuidString).pf.conf"
        defer { try? FileManager.default.removeItem(atPath: path) }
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
}
