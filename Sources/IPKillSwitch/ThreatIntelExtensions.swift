import Foundation
import SwiftUI
import CryptoKit

// MARK: - GeoIP & ASN Enrichment

struct RemoteGeoIPInfo: Equatable, Hashable, Codable {
    let ip: String
    let country: String
    let countryCode: String
    let city: String
    let isp: String
    let org: String
    let asn: String

    var flagEmoji: String {
        let emoji = AppInfo.flagEmoji(for: countryCode)
        return emoji.isEmpty ? "🌐" : emoji
    }

    var shortSummary: String {
        let label = !org.isEmpty ? org : (!isp.isEmpty ? isp : country)
        return "\(flagEmoji) \(label)"
    }

    var locationLine: String {
        [city, country].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

actor RemoteGeoIPService {
    private var cache: [String: RemoteGeoIPInfo] = [:]
    private var inFlight: Set<String> = []
    private var failed: Set<String> = []

    func getCachedOrFetchAsync(ip: String) -> RemoteGeoIPInfo? {
        if let cached = cache[ip] { return cached }
        if ThreatScannerService.isPrivateOrLocalIP(ip) || failed.contains(ip) || inFlight.contains(ip) {
            return nil
        }
        if inFlight.count >= 4 { return nil }
        inFlight.insert(ip)
        Task.detached(priority: .utility) { [weak self] in
            let info = await Self.fetch(ip: ip)
            await self?.store(ip: ip, info: info)
        }
        return nil
    }

    private func store(ip: String, info: RemoteGeoIPInfo?) {
        inFlight.remove(ip)
        if let info {
            cache[ip] = info
        } else {
            failed.insert(ip)
        }
    }

    private static func fetch(ip: String) async -> RemoteGeoIPInfo? {
        guard let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "http://ip-api.com/json/\(encoded)?fields=status,country,countryCode,city,isp,org,as") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.0
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           (json["status"] as? String) == "success" {
            return RemoteGeoIPInfo(
                ip: ip,
                country: json["country"] as? String ?? "",
                countryCode: json["countryCode"] as? String ?? "",
                city: json["city"] as? String ?? "",
                isp: json["isp"] as? String ?? "",
                org: json["org"] as? String ?? "",
                asn: json["as"] as? String ?? ""
            )
        }
        return nil
    }
}

// MARK: - Binary SHA-256 Hashing

actor BinaryHashService {
    private var cache: [String: String] = [:]

    func sha256(for path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        if let cached = cache[path] {
            return cached.isEmpty ? nil : cached
        }
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: path),
              let size = attrs[.size] as? UInt64,
              size > 0, size < 150 * 1024 * 1024,
              let handle = FileHandle(forReadingAtPath: path) else {
            cache[path] = ""
            return nil
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 256 * 1024)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}

        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        cache[path] = hex
        return hex
    }
}

// MARK: - Persistence Auditor (LaunchAgents / LaunchDaemons / Crontab)

enum PersistenceAuditScope: String, Codable, CaseIterable {
    case userLaunchAgent
    case globalLaunchAgent
    case systemLaunchDaemon
    case cronJob

    func title(l10n: L10n) -> String {
        switch self {
        case .userLaunchAgent: return l10n.t("LaunchAgent کاربر", "User LaunchAgent")
        case .globalLaunchAgent: return l10n.t("LaunchAgent عمومی", "Global LaunchAgent")
        case .systemLaunchDaemon: return l10n.t("LaunchDaemon سیستم", "System LaunchDaemon")
        case .cronJob: return l10n.t("زمان‌بندی Cron", "Cron Job")
        }
    }

    var color: Color {
        switch self {
        case .userLaunchAgent: return .blue
        case .globalLaunchAgent: return .purple
        case .systemLaunchDaemon: return .orange
        case .cronJob: return .pink
        }
    }
}

struct PersistenceEntry: Identifiable, Hashable, Codable {
    let id: String
    let label: String
    let scope: PersistenceAuditScope
    let plistPath: String
    let executablePath: String
    let runAtLoad: Bool
    let keepAlive: Bool
    let isDisabled: Bool
    let isSuspicious: Bool
    let suspicionReasonFA: String?
    let suspicionReasonEN: String?
}

enum PersistenceAuditor {
    static func scanAll() async -> [PersistenceEntry] {
        var items: [PersistenceEntry] = []
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dirs: [(String, PersistenceAuditScope)] = [
            ("\(home)/Library/LaunchAgents", .userLaunchAgent),
            ("/Library/LaunchAgents", .globalLaunchAgent),
            ("/Library/LaunchDaemons", .systemLaunchDaemon)
        ]

        for (dir, scope) in dirs {
            items.append(contentsOf: scanPlistDirectory(dir, scope: scope))
        }
        items.append(contentsOf: await scanUserCrontab())

        return items.sorted {
            if $0.isSuspicious != $1.isSuspicious { return $0.isSuspicious && !$1.isSuspicious }
            return $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending
        }
    }

    private static func scanPlistDirectory(_ dirPath: String, scope: PersistenceAuditScope) -> [PersistenceEntry] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dirPath) else { return [] }
        var results: [PersistenceEntry] = []

        for file in files where file.hasSuffix(".plist") {
            let fullPath = (dirPath as NSString).appendingPathComponent(file)
            guard let data = fm.contents(atPath: fullPath),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                continue
            }
            let label = (plist["Label"] as? String) ?? file.replacingOccurrences(of: ".plist", with: "")
            let program = plist["Program"] as? String
            let args = plist["ProgramArguments"] as? [String] ?? []
            let execPath = program ?? args.first ?? ""
            let runAtLoad = (plist["RunAtLoad"] as? Bool) ?? false
            let keepAlive: Bool
            if let b = plist["KeepAlive"] as? Bool { keepAlive = b }
            else if let d = plist["KeepAlive"] as? [String: Any], !d.isEmpty { keepAlive = true }
            else { keepAlive = false }
            let disabled = (plist["Disabled"] as? Bool) ?? false

            let (susp, reasonFA, reasonEN) = evaluate(label: label, execPath: execPath, args: args, keepAlive: keepAlive)

            results.append(PersistenceEntry(
                id: fullPath,
                label: label,
                scope: scope,
                plistPath: fullPath,
                executablePath: execPath,
                runAtLoad: runAtLoad,
                keepAlive: keepAlive,
                isDisabled: disabled,
                isSuspicious: susp,
                suspicionReasonFA: reasonFA,
                suspicionReasonEN: reasonEN
            ))
        }
        return results
    }

    private static func scanUserCrontab() async -> [PersistenceEntry] {
        let res = await ThreatScannerService.runCommand("/usr/bin/crontab", arguments: ["-l"], timeout: 3.0)
        guard res.exitCode == 0 else { return [] }
        var items: [PersistenceEntry] = []
        for (idx, rawLine) in res.stdout.split(separator: "\n").enumerated() {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let lower = line.lowercased()
            let susp = lower.contains("curl ") || lower.contains("wget ") || lower.contains("/tmp/") || lower.contains("base64") || lower.contains("python") || lower.contains("nc ")
            items.append(PersistenceEntry(
                id: "cron-\(idx)",
                label: "Crontab #\(idx + 1)",
                scope: .cronJob,
                plistPath: "crontab -l",
                executablePath: line,
                runAtLoad: true,
                keepAlive: false,
                isDisabled: false,
                isSuspicious: susp,
                suspicionReasonFA: susp ? "دستور Cron اسکریپت شبکه‌ای یا فایل موقت اجرا می‌کند." : nil,
                suspicionReasonEN: susp ? "Cron job invokes shell/network/temp script." : nil
            ))
        }
        return items
    }

    private static func evaluate(label: String, execPath: String, args: [String], keepAlive: Bool) -> (Bool, String?, String?) {
        let lowerExec = execPath.lowercased()
        let joinedArgs = args.joined(separator: " ").lowercased()
        let tempPrefixes = ["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/Users/Shared/"]
        if tempPrefixes.contains(where: { execPath.hasPrefix($0) }) {
            return (true, "اجرا از پوشه موقت یا اشتراکی (الگوی رایج تروجان).", "Launches executable from temporary or shared directory.")
        }
        if execPath.contains("/.") && !execPath.contains("/.Trash") {
            return (true, "اجرا از پوشه مخفی (Dot-folder).", "Launches executable from hidden dot-folder.")
        }
        if lowerExec.contains("/downloads/") {
            return (true, "اجرای خودکار مستقیم از پوشه Downloads.", "Auto-launches directly from Downloads folder.")
        }
        if (lowerExec.hasSuffix("/sh") || lowerExec.hasSuffix("/bash") || lowerExec.hasSuffix("/zsh") || lowerExec.hasSuffix("/python3") || lowerExec.hasSuffix("/osascript")) &&
            (joinedArgs.contains("curl ") || joinedArgs.contains("base64") || joinedArgs.contains("http://") || joinedArgs.contains("https://")) {
            return (true, "اسکریپت ماندگار که پیلود اینترنتی دانلود یا دیکد می‌کند.", "Persistent script downloads or decodes remote payload.")
        }
        if !execPath.isEmpty && execPath.hasPrefix("/") && !FileManager.default.fileExists(atPath: execPath) {
            return (true, "ورودی یتیم: فایل هدف روی دیسک وجود ندارد.", "Orphaned entry: target binary does not exist on disk.")
        }
        if keepAlive && label.lowercased().hasPrefix("com.apple.") && !execPath.hasPrefix("/System/") && !execPath.hasPrefix("/usr/") {
            return (true, "جعل نام com.apple.* برای یک فایل غیرسیستمی.", "Impersonates 'com.apple.*' label for a non-system binary.")
        }
        return (false, nil, nil)
    }

    static func unload(_ item: PersistenceEntry) async -> (Bool, String) {
        guard item.scope != .cronJob else {
            return (false, "Use 'crontab -e' to edit cron jobs.")
        }
        if item.scope == .userLaunchAgent {
            let res = await ThreatScannerService.runCommand("/bin/launchctl", arguments: ["unload", "-w", item.plistPath], timeout: 5.0)
            if res.exitCode == 0 {
                return (true, "Unloaded \(item.label)")
            }
        }
        let priv = await ThreatScannerService.runPrivileged("/bin/launchctl unload -w \"\(item.plistPath)\"")
        return (priv.exitCode == 0, priv.exitCode == 0 ? "Unloaded \(item.label)" : priv.stderr)
    }
}

// MARK: - Auto-Updating Threat Intelligence Feeds

struct ThreatFeedItem: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let descriptionFA: String
    let descriptionEN: String
    let url: String
    var isEnabled: Bool
    var lastUpdated: Date?
    var entryCount: Int
    var lastError: String?

    static let defaults: [ThreatFeedItem] = [
        ThreatFeedItem(
            id: "feodo-tracker",
            name: "Feodo Tracker (abuse.ch)",
            descriptionFA: "سرورهای فعال بات‌نت و C2 (Emotet, Dridex, QakBot)",
            descriptionEN: "Active Botnet C2 servers (Emotet, Dridex, QakBot)",
            url: "https://feodotracker.abuse.ch/downloads/ipblocklist_recommended.txt",
            isEnabled: true,
            lastUpdated: nil,
            entryCount: 0,
            lastError: nil
        ),
        ThreatFeedItem(
            id: "spamhaus-drop",
            name: "Spamhaus DROP",
            descriptionFA: "رنج‌های آی‌پی مخرب و ربوده‌شده (CIDR)",
            descriptionEN: "Hijacked / malicious netblocks (CIDR)",
            url: "https://www.spamhaus.org/drop/drop.txt",
            isEnabled: true,
            lastUpdated: nil,
            entryCount: 0,
            lastError: nil
        ),
        ThreatFeedItem(
            id: "emerging-threats",
            name: "Emerging Threats Compromised",
            descriptionFA: "میزبان‌های آلوده و سرورهای C2 بدافزار",
            descriptionEN: "Known compromised hosts and malware C2 IPs",
            url: "https://rules.emergingthreats.net/blockrules/compromised-ips.txt",
            isEnabled: false,
            lastUpdated: nil,
            entryCount: 0,
            lastError: nil
        ),
        ThreatFeedItem(
            id: "cins-army",
            name: "CINS Army Badguys",
            descriptionFA: "لیست آی‌پی‌های مهاجم و مخرب Sentinel",
            descriptionEN: "Sentinel threat intelligence bad actor IP list",
            url: "https://cinsscore.com/list/ci-badguys.txt",
            isEnabled: false,
            lastUpdated: nil,
            entryCount: 0,
            lastError: nil
        )
    ]
}

enum ThreatIntelFeedManager {
    private static var cacheDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("IPKillSwitch/feeds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func loadCached(for feeds: [ThreatFeedItem]) -> Set<String> {
        var set = Set<String>()
        for feed in feeds where feed.isEnabled {
            let file = cacheDir.appendingPathComponent("\(feed.id).txt")
            if let text = try? String(contentsOf: file, encoding: .utf8) {
                for line in text.split(separator: "\n") {
                    let s = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty { set.insert(s) }
                }
            }
        }
        return set
    }

    static func update(_ feeds: [ThreatFeedItem]) async -> ([ThreatFeedItem], Set<String>) {
        var results: [String: (Set<String>, String?)] = [:]
        await withTaskGroup(of: (String, Set<String>, String?).self) { group in
            for feed in feeds where feed.isEnabled {
                group.addTask {
                    let (entries, err) = await download(feed)
                    return (feed.id, entries, err)
                }
            }
            for await (id, entries, err) in group {
                results[id] = (entries, err)
            }
        }

        var updated: [ThreatFeedItem] = []
        var combined = Set<String>()
        for var feed in feeds {
            if feed.isEnabled, let (entries, err) = results[feed.id] {
                if let err {
                    feed.lastError = err
                    let cached = loadCached(for: [feed])
                    feed.entryCount = cached.count
                    combined.formUnion(cached)
                } else {
                    feed.lastError = nil
                    feed.lastUpdated = Date()
                    feed.entryCount = entries.count
                    combined.formUnion(entries)
                    let file = cacheDir.appendingPathComponent("\(feed.id).txt")
                    try? entries.sorted().joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
                }
            }
            updated.append(feed)
        }
        return (updated, combined)
    }

    private static func download(_ feed: ThreatFeedItem) async -> (Set<String>, String?) {
        guard let url = URL(string: feed.url) else { return ([], "Invalid URL") }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12.0
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("IPKillSwitch/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return ([], "HTTP \(http.statusCode)")
            }
            guard let text = String(data: data, encoding: .utf8) else { return ([], "Invalid text") }
            var entries = Set<String>()
            for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
                var line = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") || line.hasPrefix("//") { continue }
                if let idx = line.firstIndex(of: ";") { line = String(line[..<idx]).trimmingCharacters(in: .whitespaces) }
                if let idx = line.firstIndex(of: "#") { line = String(line[..<idx]).trimmingCharacters(in: .whitespaces) }
                if let token = line.split(whereSeparator: { $0.isWhitespace }).first {
                    let ipOrCidr = String(token)
                    let baseIP = ipOrCidr.split(separator: "/").first.map(String.init) ?? ipOrCidr
                    if ThreatScannerService.isValidIP(baseIP) {
                        entries.insert(baseIP)
                    }
                }
            }
            return (entries, nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }
}
