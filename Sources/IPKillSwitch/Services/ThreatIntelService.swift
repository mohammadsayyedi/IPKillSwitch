import Foundation

/// Fetches and parses live open-source Threat Intelligence feeds (C2 IPs and malicious CIDRs).
enum ThreatIntelService {
    static let defaultSources: [ThreatFeedSource] = [
        ThreatFeedSource(
            id: "feodo",
            name: "Abuse.ch Feodo Tracker (Botnet C2)",
            url: "https://feodotracker.abuse.ch/downloads/ipblocklist_recommended.txt",
            enabled: true,
            lastSynced: nil,
            entryCount: 0
        ),
        ThreatFeedSource(
            id: "emergingthreats",
            name: "Emerging Threats Compromised IPs",
            url: "https://rules.emergingthreats.net/blockrules/compromised-ips.txt",
            enabled: true,
            lastSynced: nil,
            entryCount: 0
        ),
        ThreatFeedSource(
            id: "spamhaus_drop",
            name: "Spamhaus DROP (Malicious CIDRs)",
            url: "https://www.spamhaus.org/drop/drop.txt",
            enabled: true,
            lastSynced: nil,
            entryCount: 0
        )
    ]

    struct SyncResult {
        let updatedSources: [ThreatFeedSource]
        let fetchedIndicators: Set<String>
        let errors: [String]
    }

    static func syncFeeds(_ sources: [ThreatFeedSource]) async -> SyncResult {
        var updatedSources = sources
        var allIndicators = Set<String>()
        var errors: [String] = []

        await withTaskGroup(of: (Int, Set<String>, String?).self) { group in
            for (index, source) in sources.enumerated() where source.enabled {
                group.addTask {
                    guard let url = URL(string: source.url) else {
                        return (index, [], "Invalid URL for \(source.name)")
                    }
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 8.0
                    req.cachePolicy = .reloadIgnoringLocalCacheData

                    do {
                        let (data, response) = try await URLSession.shared.data(for: req)
                        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                            return (index, [], "\(source.name): HTTP \(http.statusCode)")
                        }
                        guard let text = String(data: data, encoding: .utf8) else {
                            return (index, [], "\(source.name): unreadable encoding")
                        }
                        let parsed = parseIndicators(from: text)
                        return (index, parsed, nil)
                    } catch {
                        return (index, [], "\(source.name): \(error.localizedDescription)")
                    }
                }
            }

            for await (index, indicators, errorMsg) in group {
                if let err = errorMsg {
                    errors.append(err)
                } else {
                    updatedSources[index].lastSynced = Date()
                    updatedSources[index].entryCount = indicators.count
                    allIndicators.formUnion(indicators)
                }
            }
        }

        return SyncResult(
            updatedSources: updatedSources,
            fetchedIndicators: allIndicators,
            errors: errors
        )
    }

    /// Parses IPv4, IPv6, and CIDR lines from standard threat feeds (ignoring `#` and `;` comments).
    static func parseIndicators(from text: String) -> Set<String> {
        var result = Set<String>()
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
            // Spamhaus DROP format: "1.10.16.0/20 ; SBL256894"
            if let semiIdx = line.firstIndex(of: ";") {
                line = String(line[..<semiIdx]).trimmingCharacters(in: .whitespaces)
            }
            if let hashIdx = line.firstIndex(of: "#") {
                line = String(line[..<hashIdx]).trimmingCharacters(in: .whitespaces)
            }
            if FirewallManager.isValidIPOrCIDR(line) {
                result.insert(line)
            }
        }
        return result
    }
}
