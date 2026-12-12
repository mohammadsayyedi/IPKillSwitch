import Foundation

enum ThreatFeedService {
    private static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("IPKillSwitch/feeds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Loads any previously cached feed IPs/CIDRs from disk for immediate offline protection.
    static func loadCachedEntries(for sources: [ThreatFeedSource]) -> Set<String> {
        var combined = Set<String>()
        for source in sources where source.isEnabled {
            let fileURL = cacheDirectory.appendingPathComponent("\(source.id).txt")
            if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                for line in text.split(separator: "\n") {
                    let entry = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !entry.isEmpty {
                        combined.insert(entry)
                    }
                }
            }
        }
        return combined
    }

    /// Downloads all enabled Threat Intelligence feeds concurrently and updates their metadata.
    static func updateFeeds(_ sources: [ThreatFeedSource]) async -> (updatedSources: [ThreatFeedSource], allEntries: Set<String>) {
        var results: [String: (entries: Set<String>, error: String?)] = [:]

        await withTaskGroup(of: (String, Set<String>, String?).self) { group in
            for source in sources where source.isEnabled {
                group.addTask {
                    let (entries, err) = await downloadFeed(source)
                    return (source.id, entries, err)
                }
            }
            for await (id, entries, err) in group {
                results[id] = (entries, err)
            }
        }

        var updatedSources: [ThreatFeedSource] = []
        var allEntries = Set<String>()

        for var source in sources {
            if source.isEnabled, let res = results[source.id] {
                if let err = res.error {
                    source.lastError = err
                    // Keep cached entries if download failed
                    let cached = loadCachedEntries(for: [source])
                    allEntries.formUnion(cached)
                    source.entryCount = cached.count
                } else {
                    source.lastError = nil
                    source.lastUpdated = Date()
                    source.entryCount = res.entries.count
                    allEntries.formUnion(res.entries)
                    saveCache(entries: res.entries, for: source.id)
                }
            } else if !source.isEnabled {
                source.lastError = nil
            }
            updatedSources.append(source)
        }

        return (updatedSources, allEntries)
    }

    private static func downloadFeed(_ source: ThreatFeedSource) async -> (Set<String>, String?) {
        guard let url = URL(string: source.url) else {
            return ([], "Invalid URL")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12.0
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("IPKillSwitch-macOS/2.7.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return ([], "HTTP \(http.statusCode)")
            }
            guard let text = String(data: data, encoding: .utf8) else {
                return ([], "Unreadable response")
            }
            let parsed = parseFeedText(text)
            return (parsed, nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }

    /// Parses IP / CIDR blocklists (supports `#` comments, `;` Spamhaus comments, and whitespace delimiters).
    static func parseFeedText(_ text: String) -> Set<String> {
        var entries = Set<String>()
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") || line.hasPrefix("//") {
                continue
            }
            // Strip inline Spamhaus `; SBL...` or `# comment`
            if let semiIdx = line.firstIndex(of: ";") {
                line = String(line[..<semiIdx]).trimmingCharacters(in: .whitespaces)
            }
            if let hashIdx = line.firstIndex(of: "#") {
                line = String(line[..<hashIdx]).trimmingCharacters(in: .whitespaces)
            }
            // Take first whitespace-separated token
            if let token = line.split(whereSeparator: { $0.isWhitespace }).first {
                let candidate = String(token)
                if FirewallManager.isValidIPOrCIDR(candidate) {
                    entries.insert(candidate)
                }
            }
        }
        return entries
    }

    private static func saveCache(entries: Set<String>, for feedID: String) {
        let fileURL = cacheDirectory.appendingPathComponent("\(feedID).txt")
        let content = entries.sorted().joined(separator: "\n")
        try? content.write(to: fileURL, atomically: true, encoding: .utf8)
    }
}
