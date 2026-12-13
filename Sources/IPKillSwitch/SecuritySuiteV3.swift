import Foundation
import SwiftUI
import AppKit

// MARK: - 1. Sensitive File Guard

struct SensitiveFileMatch: Identifiable, Hashable {
    let id = UUID()
    let timestamp: Date
    let pid: Int32
    let processName: String
    let path: String
    let categoryFA: String
    let categoryEN: String
    let severity: ThreatSeverity
}

enum SensitivePathGuard {
    struct Rule {
        let pattern: String
        let categoryFA: String
        let categoryEN: String
        let severity: ThreatSeverity
    }

    static let rules: [Rule] = [
        Rule(pattern: "/.ssh/", categoryFA: "کلیدهای SSH", categoryEN: "SSH Keys", severity: .critical),
        Rule(pattern: "/.aws/", categoryFA: "کلیدهای AWS", categoryEN: "AWS Credentials", severity: .critical),
        Rule(pattern: "/.config/gcloud", categoryFA: "کلیدهای Google Cloud", categoryEN: "GCP Credentials", severity: .critical),
        Rule(pattern: "/.kube/", categoryFA: "تنظیمات Kubernetes", categoryEN: "Kubernetes Config", severity: .critical),
        Rule(pattern: "/.docker/config.json", categoryFA: "توکن Docker", categoryEN: "Docker Auth Config", severity: .critical),
        Rule(pattern: "/.gnupg/", categoryFA: "کلیدهای GPG", categoryEN: "GPG Private Keys", severity: .critical),
        Rule(pattern: "/Library/Keychains/", categoryFA: "کی‌چین سیستم (Keychain)", categoryEN: "macOS Keychain", severity: .critical),
        Rule(pattern: "/.netrc", categoryFA: "رمزهای .netrc", categoryEN: ".netrc Credentials", severity: .critical),
        Rule(pattern: "/.git-credentials", categoryFA: "توکن‌های Git", categoryEN: "Git Credentials", severity: .critical),
        Rule(pattern: "/.npmrc", categoryFA: "توکن npm", categoryEN: "npm Auth Config", severity: .suspicious),
        Rule(pattern: "/.pypirc", categoryFA: "توکن PyPI", categoryEN: "PyPI Auth Config", severity: .suspicious),
        Rule(pattern: "/.env", categoryFA: "فایل محرمانه .env", categoryEN: "Secret .env File", severity: .critical),
        Rule(pattern: "/Cookies", categoryFA: "کوکی‌های مرورگر", categoryEN: "Browser Cookies", severity: .suspicious),
        Rule(pattern: "/Login Data", categoryFA: "رمزهای ذخیره مرورگر", categoryEN: "Browser Saved Passwords", severity: .critical),
        Rule(pattern: "/Application Support/Exodus", categoryFA: "کیف پول کریپتو (Exodus)", categoryEN: "Crypto Wallet (Exodus)", severity: .critical),
        Rule(pattern: "/.electrum/", categoryFA: "کیف پول کریپتو (Electrum)", categoryEN: "Crypto Wallet (Electrum)", severity: .critical),
        Rule(pattern: "/Library/Messages/chat.db", categoryFA: "دیتابیس پیام‌های iMessage", categoryEN: "iMessage Database", severity: .critical),
        Rule(pattern: "/Library/Mail/", categoryFA: "ایمیل‌های Apple Mail", categoryEN: "Apple Mail Storage", severity: .suspicious)
    ]

    static func check(path: String, processName: String) -> (categoryFA: String, categoryEN: String, severity: ThreatSeverity)? {
        let lowerPath = path.lowercased()
        let lowerProc = processName.lowercased()

        // Ignore benign Apple system daemons reading Keychain/Mail
        if lowerPath.contains("/library/keychains/") &&
            (lowerProc.contains("securityd") || lowerProc.contains("secd") || lowerProc.contains("trustd") || lowerProc.contains("keychain")) {
            return nil
        }

        for rule in rules {
            if lowerPath.contains(rule.pattern.lowercased()) {
                // Skip browsers reading their own cookies
                if (rule.pattern == "/Cookies" || rule.pattern == "/Login Data") &&
                    (lowerProc.contains("chrome") || lowerProc.contains("safari") || lowerProc.contains("firefox") || lowerProc.contains("brave") || lowerProc.contains("arc") || lowerProc.contains("edge")) {
                    continue
                }
                return (rule.categoryFA, rule.categoryEN, rule.severity)
            }
        }
        return nil
    }
}

// MARK: - 2. Per-App Firewall Rules & New-App Connection Alerts

enum PerAppRuleAction: String, Codable, CaseIterable {
    case allow = "Allow"
    case block = "Block"
}

struct PerAppRule: Identifiable, Codable, Hashable {
    let id: UUID
    let processName: String
    let executablePath: String
    let destination: String // "*" for all internet, or specific IP/domain
    var action: PerAppRuleAction
    let createdAt: Date

    init(
        id: UUID = UUID(),
        processName: String,
        executablePath: String,
        destination: String = "*",
        action: PerAppRuleAction,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.processName = processName
        self.executablePath = executablePath
        self.destination = destination
        self.action = action
        self.createdAt = createdAt
    }
}

struct NewAppConnectionAlert: Identifiable, Hashable {
    let id = UUID()
    let pid: Int32
    let processName: String
    let executablePath: String
    let remoteIP: String
    let remotePort: Int
    let hostname: String?
    let countryFlag: String?
    let timestamp: Date
}

// MARK: - 3. 24-Hour App Behavior Profile

struct AppBehavior24hRecord: Identifiable, Codable, Hashable {
    var id: String { processName }
    let processName: String
    var executablePath: String
    var totalBytesOut: UInt64
    var totalBytesIn: UInt64
    var countries: Set<String> // ISO country codes e.g. US, DE
    var domains: Set<String>
    var remoteIPs: Set<String>
    var sensitiveFileHits: Int
    var lastSeen: Date
    var firstSeen: Date

    var formattedOut: String {
        ByteCountFormatter.string(fromByteCount: Int64(totalBytesOut), countStyle: .binary)
    }

    var formattedIn: String {
        ByteCountFormatter.string(fromByteCount: Int64(totalBytesIn), countStyle: .binary)
    }

    func summary(l10n: L10n) -> String {
        let flags = countries.sorted().prefix(5).map { AppInfo.flagEmoji(for: $0) }.joined(separator: " ")
        let countryPartFA = countries.isEmpty ? "بدون اتصال خارجی" : "متصل به \(countries.count) کشور (\(flags))"
        let countryPartEN = countries.isEmpty ? "no external countries" : "connected to \(countries.count) countries (\(flags))"
        let sensFA = sensitiveFileHits > 0 ? " • ⚠️ \(sensitiveFileHits) دسترسی به فایل حساس" : ""
        let sensEN = sensitiveFileHits > 0 ? " • ⚠️ \(sensitiveFileHits) sensitive file touches" : ""
        return l10n.t(
            "آپلود \(formattedOut) • دانلود \(formattedIn) • \(countryPartFA)\(sensFA)",
            "Upload \(formattedOut) • Download \(formattedIn) • \(countryPartEN)\(sensEN)"
        )
    }
}

// MARK: - 4. Network Profiles (Home / Work / Public Wi-Fi)

enum NetworkProfileType: String, Codable, CaseIterable, Identifiable {
    case home = "Home"
    case work = "Work"
    case publicWiFi = "Public Wi-Fi"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .work: return "building.2.fill"
        case .publicWiFi: return "wifi.exclamationmark"
        }
    }

    var color: Color {
        switch self {
        case .home: return .green
        case .work: return .blue
        case .publicWiFi: return .orange
        }
    }

    func title(l10n: L10n) -> String {
        switch self {
        case .home: return l10n.t("خانه", "Home")
        case .work: return l10n.t("محل کار", "Work")
        case .publicWiFi: return l10n.t("وای‌فای عمومی", "Public Wi-Fi")
        }
    }
}

struct NetworkProfile: Identifiable, Codable, Hashable {
    var id: NetworkProfileType { type }
    let type: NetworkProfileType
    var ssids: [String]
    var autoArmKillSwitch: Bool
    var enableStrictVPN: Bool
    var askOnNewAppConnection: Bool
    var sensitiveFileWatch: Bool

    static let defaults: [NetworkProfile] = [
        NetworkProfile(
            type: .home,
            ssids: [],
            autoArmKillSwitch: false,
            enableStrictVPN: false,
            askOnNewAppConnection: false,
            sensitiveFileWatch: true
        ),
        NetworkProfile(
            type: .work,
            ssids: [],
            autoArmKillSwitch: true,
            enableStrictVPN: false,
            askOnNewAppConnection: true,
            sensitiveFileWatch: true
        ),
        NetworkProfile(
            type: .publicWiFi,
            ssids: [],
            autoArmKillSwitch: true,
            enableStrictVPN: true,
            askOnNewAppConnection: true,
            sensitiveFileWatch: true
        )
    ]
}

// MARK: - 5. Country Coordinates Lookup (for Live Geo Map)

enum CountryCoordinates {
    static let coords: [String: (lat: Double, lon: Double, name: String)] = [
        "US": (39.8, -98.5, "United States"),
        "CA": (56.1, -106.3, "Canada"),
        "MX": (23.6, -102.5, "Mexico"),
        "BR": (-14.2, -51.9, "Brazil"),
        "AR": (-38.4, -63.6, "Argentina"),
        "CL": (-35.6, -71.5, "Chile"),
        "CO": (4.5, -74.2, "Colombia"),
        "GB": (55.3, -3.4, "United Kingdom"),
        "IE": (53.4, -8.2, "Ireland"),
        "FR": (46.2, 2.2, "France"),
        "DE": (51.1, 10.4, "Germany"),
        "NL": (52.1, 5.2, "Netherlands"),
        "BE": (50.5, 4.4, "Belgium"),
        "CH": (46.8, 8.2, "Switzerland"),
        "AT": (47.5, 14.5, "Austria"),
        "IT": (41.8, 12.5, "Italy"),
        "ES": (40.4, -3.7, "Spain"),
        "PT": (39.3, -8.2, "Portugal"),
        "SE": (60.1, 18.6, "Sweden"),
        "NO": (60.4, 8.4, "Norway"),
        "FI": (61.9, 25.7, "Finland"),
        "DK": (56.2, 9.5, "Denmark"),
        "PL": (51.9, 19.1, "Poland"),
        "CZ": (49.8, 15.4, "Czechia"),
        "RO": (45.9, 24.9, "Romania"),
        "UA": (48.3, 31.1, "Ukraine"),
        "RU": (61.5, 105.3, "Russia"),
        "TR": (38.9, 35.2, "Turkey"),
        "GR": (39.0, 21.8, "Greece"),
        "IR": (32.4, 53.6, "Iran"),
        "AE": (23.4, 53.8, "UAE"),
        "SA": (23.8, 45.0, "Saudi Arabia"),
        "QA": (25.3, 51.1, "Qatar"),
        "IL": (31.0, 34.8, "Israel"),
        "EG": (26.8, 30.8, "Egypt"),
        "ZA": (-30.5, 22.9, "South Africa"),
        "NG": (9.0, 8.6, "Nigeria"),
        "IN": (20.5, 78.9, "India"),
        "PK": (30.3, 69.3, "Pakistan"),
        "CN": (35.8, 104.1, "China"),
        "HK": (22.3, 114.1, "Hong Kong"),
        "TW": (23.6, 120.9, "Taiwan"),
        "JP": (36.2, 138.2, "Japan"),
        "KR": (35.9, 127.7, "South Korea"),
        "SG": (1.3, 103.8, "Singapore"),
        "MY": (4.2, 101.9, "Malaysia"),
        "TH": (15.8, 100.9, "Thailand"),
        "VN": (14.0, 108.2, "Vietnam"),
        "ID": (-0.7, 113.9, "Indonesia"),
        "PH": (12.8, 121.7, "Philippines"),
        "AU": (-25.2, 133.7, "Australia"),
        "NZ": (-40.9, 174.8, "New Zealand"),
        "IS": (64.9, -19.0, "Iceland"),
        "LU": (49.8, 6.1, "Luxembourg"),
        "BG": (42.7, 25.4, "Bulgaria"),
        "HU": (47.1, 19.5, "Hungary"),
        "SK": (48.6, 19.6, "Slovakia"),
        "RS": (44.0, 21.0, "Serbia"),
        "HR": (45.1, 15.2, "Croatia"),
        "LT": (55.1, 23.8, "Lithuania"),
        "LV": (56.8, 24.6, "Latvia"),
        "EE": (58.5, 25.0, "Estonia"),
        "KZ": (48.0, 66.9, "Kazakhstan"),
        "AM": (40.0, 45.0, "Armenia"),
        "GE": (42.3, 43.3, "Georgia"),
        "AZ": (40.1, 47.5, "Azerbaijan")
    ]

    static func coordinate(for countryCode: String) -> (lat: Double, lon: Double, name: String)? {
        coords[countryCode.uppercased()]
    }
}

// MARK: - Unified Security Suite v3.0 Controller

@MainActor
final class SecuritySuiteV3Controller: ObservableObject {
    // Per-App Firewall
    @Published var perAppRules: [PerAppRule] = []
    @Published var askOnNewAppConnection: Bool = false {
        didSet { UserDefaults.standard.set(askOnNewAppConnection, forKey: "v3_askOnNewApp") }
    }
    @Published var pendingAppAlerts: [NewAppConnectionAlert] = []

    // Sensitive File Watch
    @Published var sensitiveFileWatchEnabled: Bool = true {
        didSet { UserDefaults.standard.set(sensitiveFileWatchEnabled, forKey: "v3_sensitiveWatch") }
    }
    @Published var sensitiveAlerts: [SensitiveFileMatch] = []

    // 24h App Behavior Store
    @Published var behaviorRecords: [String: AppBehavior24hRecord] = [:]

    // Network Profiles
    @Published var profiles: [NetworkProfile] = NetworkProfile.defaults
    @Published var activeProfileType: NetworkProfileType = .home
    @Published var autoSwitchProfilesBySSID: Bool = true {
        didSet { UserDefaults.standard.set(autoSwitchProfilesBySSID, forKey: "v3_autoSwitchProfiles") }
    }
    @Published var lastProfileSwitchMessage: String? = nil

    // Command Palette
    @Published var showCommandPalette: Bool = false

    private var seenProcessNamesForAlerts: Set<String> = []
    private var lastTrackedSSID: String = ""
    private var lastSensitiveKeys: Set<String> = []

    private let appSupportURL: URL
    private let rulesURL: URL
    private let behaviorURL: URL
    private let profilesURL: URL

    var activeProfile: NetworkProfile {
        profiles.first(where: { $0.type == activeProfileType }) ?? NetworkProfile.defaults[0]
    }

    var sortedBehaviorRecords: [AppBehavior24hRecord] {
        behaviorRecords.values.sorted { lhs, rhs in
            let lTotal = lhs.totalBytesOut + lhs.totalBytesIn
            let rTotal = rhs.totalBytesOut + rhs.totalBytesIn
            if lTotal != rTotal { return lTotal > rTotal }
            return lhs.lastSeen > rhs.lastSeen
        }
    }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.appSupportURL = base.appendingPathComponent("IPKillSwitch", isDirectory: true)
        self.rulesURL = appSupportURL.appendingPathComponent("per_app_rules.json")
        self.behaviorURL = appSupportURL.appendingPathComponent("app_behavior_24h.json")
        self.profilesURL = appSupportURL.appendingPathComponent("network_profiles.json")
        try? FileManager.default.createDirectory(at: appSupportURL, withIntermediateDirectories: true)

        let ud = UserDefaults.standard
        if ud.object(forKey: "v3_askOnNewApp") != nil {
            askOnNewAppConnection = ud.bool(forKey: "v3_askOnNewApp")
        }
        if ud.object(forKey: "v3_sensitiveWatch") != nil {
            sensitiveFileWatchEnabled = ud.bool(forKey: "v3_sensitiveWatch")
        }
        if ud.object(forKey: "v3_autoSwitchProfiles") != nil {
            autoSwitchProfilesBySSID = ud.bool(forKey: "v3_autoSwitchProfiles")
        }
        if let savedProfile = ud.string(forKey: "v3_activeProfile"),
           let pType = NetworkProfileType(rawValue: savedProfile) {
            activeProfileType = pType
        }

        loadAll()
    }

    // MARK: - Per-App Firewall Logic

    func isProcessBlocked(_ processName: String, destination: String? = nil) -> Bool {
        perAppRules.contains { rule in
            rule.processName.caseInsensitiveCompare(processName) == .orderedSame &&
            rule.action == .block &&
            (rule.destination == "*" || (destination != nil && rule.destination == destination))
        }
    }

    func setPerAppRule(
        processName: String,
        executablePath: String,
        destination: String = "*",
        action: PerAppRuleAction,
        coordinator: AppCoordinator
    ) {
        perAppRules.removeAll {
            $0.processName.caseInsensitiveCompare(processName) == .orderedSame && $0.destination == destination
        }
        perAppRules.insert(
            PerAppRule(processName: processName, executablePath: executablePath, destination: destination, action: action),
            at: 0
        )
        pendingAppAlerts.removeAll { $0.processName.caseInsensitiveCompare(processName) == .orderedSame }
        seenProcessNamesForAlerts.insert(processName.lowercased())
        saveRules()

        if action == .block {
            // Immediately block active external IPs of this process in PF
            let matchingConns = coordinator.threatMonitor.connections.filter {
                $0.processName.caseInsensitiveCompare(processName) == .orderedSame &&
                !ThreatScannerService.isPrivateOrLocalIP($0.remoteIP) &&
                (destination == "*" || $0.remoteIP == destination)
            }
            Task {
                for conn in matchingConns {
                    await coordinator.threatMonitor.blockIP(conn.remoteIP, l10n: coordinator.l10n)
                }
            }
        }
    }

    func removePerAppRule(_ rule: PerAppRule) {
        perAppRules.removeAll { $0.id == rule.id }
        saveRules()
    }

    func dismissAlert(_ alert: NewAppConnectionAlert) {
        pendingAppAlerts.removeAll { $0.id == alert.id }
        seenProcessNamesForAlerts.insert(alert.processName.lowercased())
    }

    /// Evaluates live outbound connections for Per-App Firewall rules, New-App alerts, and 24h Behavior tracking.
    func ingestConnections(_ connections: [OutboundConnectionRecord], coordinator: AppCoordinator) {
        let now = Date()
        let cutoff = now.addingTimeInterval(-86400) // 24h window

        // Prune records older than 24h
        behaviorRecords = behaviorRecords.filter { $0.value.lastSeen >= cutoff }

        // Seed initial seen processes so we don't spam alerts on launch
        if seenProcessNamesForAlerts.isEmpty && !connections.isEmpty {
            for conn in connections {
                seenProcessNamesForAlerts.insert(conn.processName.lowercased())
            }
        }

        for conn in connections {
            // 1. Update 24h behavior profile
            var rec = behaviorRecords[conn.processName] ?? AppBehavior24hRecord(
                processName: conn.processName,
                executablePath: conn.executablePath,
                totalBytesOut: 0,
                totalBytesIn: 0,
                countries: [],
                domains: [],
                remoteIPs: [],
                sensitiveFileHits: 0,
                lastSeen: now,
                firstSeen: now
            )
            rec.executablePath = conn.executablePath
            rec.totalBytesOut = max(rec.totalBytesOut, conn.bytesOut)
            rec.totalBytesIn = max(rec.totalBytesIn, conn.bytesIn)
            if let cc = conn.geoIP?.countryCode, !cc.isEmpty {
                rec.countries.insert(cc.uppercased())
            }
            if let host = conn.remoteHostname, !host.isEmpty {
                rec.domains.insert(host)
            }
            if !ThreatScannerService.isPrivateOrLocalIP(conn.remoteIP) {
                rec.remoteIPs.insert(conn.remoteIP)
            }
            rec.lastSeen = now
            behaviorRecords[conn.processName] = rec

            // 2. Enforce Per-App Block Rules automatically
            if !ThreatScannerService.isPrivateOrLocalIP(conn.remoteIP),
               isProcessBlocked(conn.processName, destination: conn.remoteIP),
               !coordinator.threatMonitor.blockedIPs.contains(conn.remoteIP) {
                Task {
                    await coordinator.threatMonitor.blockIP(conn.remoteIP, l10n: coordinator.l10n)
                }
            }

            // 3. New-App Connection Prompt (Little Snitch style)
            if askOnNewAppConnection,
               !ThreatScannerService.isPrivateOrLocalIP(conn.remoteIP),
               conn.signatureStatus != .appleSigned,
               !seenProcessNamesForAlerts.contains(conn.processName.lowercased()),
               !perAppRules.contains(where: { $0.processName.caseInsensitiveCompare(conn.processName) == .orderedSame }) {
                seenProcessNamesForAlerts.insert(conn.processName.lowercased())
                let flag = conn.geoIP.map { AppInfo.flagEmoji(for: $0.countryCode) }
                let alert = NewAppConnectionAlert(
                    pid: conn.pid,
                    processName: conn.processName,
                    executablePath: conn.executablePath,
                    remoteIP: conn.remoteIP,
                    remotePort: conn.remotePort,
                    hostname: conn.remoteHostname,
                    countryFlag: flag,
                    timestamp: now
                )
                pendingAppAlerts.insert(alert, at: 0)
                if pendingAppAlerts.count > 8 {
                    pendingAppAlerts.removeLast(pendingAppAlerts.count - 8)
                }
            }
        }

        saveBehavior()
    }

    // MARK: - Sensitive File Alert Ingestion

    func recordSensitiveFileAccess(pid: Int32, processName: String, path: String, categoryFA: String, categoryEN: String, severity: ThreatSeverity) {
        guard sensitiveFileWatchEnabled else { return }
        let key = "\(pid)-\(path)"
        guard !lastSensitiveKeys.contains(key) else { return }
        lastSensitiveKeys.insert(key)

        let match = SensitiveFileMatch(
            timestamp: Date(),
            pid: pid,
            processName: processName,
            path: path,
            categoryFA: categoryFA,
            categoryEN: categoryEN,
            severity: severity
        )
        sensitiveAlerts.insert(match, at: 0)
        if sensitiveAlerts.count > 100 {
            sensitiveAlerts.removeLast(sensitiveAlerts.count - 100)
        }

        if var rec = behaviorRecords[processName] {
            rec.sensitiveFileHits += 1
            behaviorRecords[processName] = rec
            saveBehavior()
        }
    }

    func clearSensitiveAlerts() {
        sensitiveAlerts.removeAll()
        lastSensitiveKeys.removeAll()
    }

    // MARK: - Network Profiles (SSID Auto-Switching)

    func applyProfile(_ type: NetworkProfileType, coordinator: AppCoordinator, reason: String? = nil) {
        activeProfileType = type
        UserDefaults.standard.set(type.rawValue, forKey: "v3_activeProfile")
        guard let profile = profiles.first(where: { $0.type == type }) else { return }

        askOnNewAppConnection = profile.askOnNewAppConnection
        sensitiveFileWatchEnabled = profile.sensitiveFileWatch

        if profile.autoArmKillSwitch && coordinator.protectionState == .disarmed {
            coordinator.armProtection()
        }

        if let reason {
            lastProfileSwitchMessage = reason
        } else {
            lastProfileSwitchMessage = coordinator.l10n.t(
                "پروفایل شبکه به «\(type.title(l10n: coordinator.l10n))» تغییر کرد.",
                "Switched network profile to \(type.rawValue)."
            )
        }
    }

    func assignCurrentSSID(_ ssid: String, to type: NetworkProfileType) {
        let trimmed = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        for idx in profiles.indices {
            profiles[idx].ssids.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
            if profiles[idx].type == type {
                profiles[idx].ssids.append(trimmed)
            }
        }
        saveProfiles()
    }

    func updateProfile(_ updated: NetworkProfile) {
        if let idx = profiles.firstIndex(where: { $0.type == updated.type }) {
            profiles[idx] = updated
            saveProfiles()
        }
    }

    func handleSSIDChange(_ ssid: String, coordinator: AppCoordinator) {
        let trimmed = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard autoSwitchProfilesBySSID, !trimmed.isEmpty, trimmed != lastTrackedSSID else { return }
        lastTrackedSSID = trimmed

        if let matched = profiles.first(where: { $0.ssids.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) }) {
            if matched.type != activeProfileType {
                applyProfile(
                    matched.type,
                    coordinator: coordinator,
                    reason: coordinator.l10n.t(
                        "وای‌فای «\(trimmed)» شناسایی شد ← پروفایل «\(matched.type.title(l10n: coordinator.l10n))» فعال شد.",
                        "Wi-Fi '\(trimmed)' matched → activated \(matched.type.rawValue) profile."
                    )
                )
            }
        }
    }

    // MARK: - Persistence

    private func loadAll() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: rulesURL),
           let loaded = try? decoder.decode([PerAppRule].self, from: data) {
            perAppRules = loaded
        }
        if let data = try? Data(contentsOf: behaviorURL),
           let loaded = try? decoder.decode([String: AppBehavior24hRecord].self, from: data) {
            behaviorRecords = loaded
        }
        if let data = try? Data(contentsOf: profilesURL),
           let loaded = try? decoder.decode([NetworkProfile].self, from: data), !loaded.isEmpty {
            profiles = loaded
        }
    }

    private func saveRules() {
        if let data = try? JSONEncoder().encode(perAppRules) {
            try? data.write(to: rulesURL, options: .atomic)
        }
    }

    private func saveBehavior() {
        if let data = try? JSONEncoder().encode(behaviorRecords) {
            try? data.write(to: behaviorURL, options: .atomic)
        }
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            try? data.write(to: profilesURL, options: .atomic)
        }
    }
}
