import Foundation
import Darwin

actor NetworkMonitorService {
    private let signatureInspector = SignatureInspector()
    private let geoIPService = GeoIPService()
    private var dnsCache: [String: String] = [:]
    private var dnsInFlight: Set<String> = []
    private var beaconTracker: [String: Int] = [:] // "\(pid)-\(remoteIP)" -> seen count

    /// Scans active outbound TCP/UDP connections on macOS with process, bytes, signature, GeoIP, SHA-256, persistence, and threat analysis.
    func scanConnections(
        trustedProcesses: Set<String>,
        threatFeedIPs: Set<String>,
        blockedIPs: Set<String>,
        persistenceItems: [PersistenceItem]
    ) async -> [NetworkConnection] {
        async let lsofTask = ShellRunner.run("/usr/sbin/lsof", arguments: ["-i", "-n", "-P", "-F", "pcLnPT"], timeout: 5.0)
        async let nettopTask = fetchProcessTraffic()

        let lsofResult = await lsofTask
        let trafficByPID = await nettopTask

        let rawEntries = parseLsofOutput(lsofResult.stdout)

        // Deduplicate entries first
        var uniqueEntries: [RawLsofEntry] = []
        var seenIDs = Set<String>()
        for entry in rawEntries {
            let connID = "\(entry.pid)-\(entry.proto)-\(entry.remoteIP):\(entry.remotePort)"
            if seenIDs.insert(connID).inserted {
                uniqueEntries.append(entry)
            }
        }

        // Map persistence items by executable path for O(1) lookup
        var persistenceByPath: [String: PersistenceItem] = [:]
        for item in persistenceItems where !item.executablePath.isEmpty {
            persistenceByPath[item.executablePath] = item
        }

        // Resolve executable paths quickly via proc_pidpath
        var pathByPID: [Int32: String] = [:]
        var uniquePaths = Set<String>()
        for entry in uniqueEntries {
            if pathByPID[entry.pid] == nil {
                let path = await signatureInspector.inspectPath(for: entry.pid, fallbackName: entry.command)
                pathByPID[entry.pid] = path
                if path.hasPrefix("/") {
                    uniquePaths.insert(path)
                }
            }
        }

        // Inspect code signatures and SHA-256 concurrently for all unique paths
        let inspector = self.signatureInspector
        var sigByPath: [String: CodeSignatureStatus] = [:]
        var shaByPath: [String: String] = [:]
        await withTaskGroup(of: (String, CodeSignatureStatus, String?).self) { group in
            for path in uniquePaths {
                group.addTask {
                    let status = await inspector.signatureStatus(for: path)
                    let hash = await inspector.sha256Hash(for: path)
                    return (path, status, hash)
                }
            }
            for await (path, status, hash) in group {
                sigByPath[path] = status
                if let hash { shaByPath[path] = hash }
            }
        }

        var results: [NetworkConnection] = []
        let now = Date()

        for entry in uniqueEntries {
            let connID = "\(entry.pid)-\(entry.proto)-\(entry.remoteIP):\(entry.remotePort)"
            let execPath = pathByPID[entry.pid] ?? entry.command
            let sigStatus = sigByPath[execPath] ?? .unknown
            let sha256 = shaByPath[execPath]
            let persistence = persistenceByPath[execPath]

            let beaconKey = "\(entry.pid)-\(entry.remoteIP)"
            let count = (beaconTracker[beaconKey] ?? 0) + 1
            beaconTracker[beaconKey] = count

            let traffic = trafficByPID[entry.pid] ?? (bytesIn: 0, bytesOut: 0)
            let hostname = getCachedHostnameOrResolveAsync(ip: entry.remoteIP)
            let geoIP = await geoIPService.getCachedOrFetchAsync(ip: entry.remoteIP)

            let assessment = ThreatAnalyzer.analyze(
                processName: entry.command,
                executablePath: execPath,
                remoteIP: entry.remoteIP,
                remotePort: entry.remotePort,
                remoteHostname: hostname,
                protocolType: entry.proto,
                bytesOut: traffic.bytesOut,
                bytesIn: traffic.bytesIn,
                signatureStatus: sigStatus,
                beaconCount: count,
                trustedProcesses: trustedProcesses,
                threatFeedIPs: threatFeedIPs,
                blockedIPs: blockedIPs
            )

            let connection = NetworkConnection(
                id: connID,
                pid: entry.pid,
                processName: entry.command,
                executablePath: execPath,
                binarySHA256: sha256,
                user: entry.user,
                protocolType: entry.proto,
                localEndpoint: entry.localEndpoint,
                remoteIP: entry.remoteIP,
                remotePort: entry.remotePort,
                remoteHostname: hostname,
                geoIP: geoIP,
                state: entry.state,
                bytesOut: traffic.bytesOut,
                bytesIn: traffic.bytesIn,
                signatureStatus: sigStatus,
                persistenceItem: persistence,
                threatScore: assessment.score,
                threatLevel: assessment.level,
                threatReasons: assessment.reasons,
                beaconCount: count,
                lastSeen: now
            )
            results.append(connection)
        }

        return results.sorted {
            if $0.threatScore != $1.threatScore {
                return $0.threatScore > $1.threatScore
            }
            if $0.bytesOut != $1.bytesOut {
                return $0.bytesOut > $1.bytesOut
            }
            return $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending
        }
    }

    private struct RawLsofEntry {
        let pid: Int32
        let command: String
        let user: String
        let proto: String
        let localEndpoint: String
        let remoteIP: String
        let remotePort: Int
        let state: String
    }

    private func parseLsofOutput(_ output: String) -> [RawLsofEntry] {
        var entries: [RawLsofEntry] = []
        var currentPID: Int32 = 0
        var currentCmd = ""
        var currentUser = ""
        var currentProto = "TCP"
        var currentName = ""
        var currentState = ""

        func flushSocketIfValid() {
            guard currentPID > 0, !currentName.isEmpty, currentName.contains("->") else { return }
            let parts = currentName.components(separatedBy: "->")
            guard parts.count == 2 else { return }
            let local = parts[0]
            let remote = parts[1]

            guard let (remoteIP, remotePort) = parseHostPort(remote) else { return }
            entries.append(RawLsofEntry(
                pid: currentPID,
                command: currentCmd,
                user: currentUser,
                proto: currentProto,
                localEndpoint: local,
                remoteIP: remoteIP,
                remotePort: remotePort,
                state: currentState.isEmpty ? (currentProto == "UDP" ? "ACTIVE" : "CONNECTED") : currentState
            ))
        }

        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let prefix = line.first else { continue }
            let value = String(line.dropFirst())
            switch prefix {
            case "p":
                flushSocketIfValid()
                currentName = ""
                currentState = ""
                currentPID = Int32(value) ?? 0
            case "c":
                currentCmd = value
            case "L":
                currentUser = value
            case "P":
                currentProto = value
            case "n":
                if !currentName.isEmpty {
                    flushSocketIfValid()
                    currentState = ""
                }
                currentName = value
            case "T":
                if value.hasPrefix("ST=") {
                    currentState = String(value.dropFirst(3))
                }
            default:
                break
            }
        }
        flushSocketIfValid()
        return entries
    }

    private func parseHostPort(_ endpoint: String) -> (String, Int)? {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") {
            guard let closeIdx = trimmed.firstIndex(of: "]") else { return nil }
            let ip = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
            let afterBracket = trimmed[trimmed.index(after: closeIdx)...]
            guard afterBracket.hasPrefix(":"), let port = Int(afterBracket.dropFirst()) else { return nil }
            return (ip, port)
        } else {
            guard let colonIdx = trimmed.lastIndex(of: ":") else { return nil }
            let ip = String(trimmed[..<colonIdx])
            let portStr = String(trimmed[trimmed.index(after: colonIdx)...])
            guard let port = Int(portStr) else { return nil }
            return (ip, port)
        }
    }

    /// Reads per-process cumulative bytes_in and bytes_out using macOS `nettop`.
    private func fetchProcessTraffic() async -> [Int32: (bytesIn: UInt64, bytesOut: UInt64)] {
        let result = await ShellRunner.run(
            "/usr/bin/nettop",
            arguments: ["-P", "-L", "1", "-J", "bytes_in,bytes_out", "-x"],
            timeout: 4.0
        )
        guard result.exitCode == 0 else { return [:] }

        var map: [Int32: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
        for line in result.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let cols = line.split(separator: ",", omittingEmptySubsequences: false)
            guard cols.count >= 3 else { continue }
            let procField = String(cols[0])
            guard let dotIdx = procField.lastIndex(of: "."),
                  let pid = Int32(procField[procField.index(after: dotIdx)...]) else {
                continue
            }
            let bIn = UInt64(cols[1].trimmingCharacters(in: .whitespaces)) ?? 0
            let bOut = UInt64(cols[2].trimmingCharacters(in: .whitespaces)) ?? 0
            map[pid] = (bytesIn: bIn, bytesOut: bOut)
        }
        return map
    }

    private func getCachedHostnameOrResolveAsync(ip: String) -> String? {
        if let cached = dnsCache[ip] {
            return cached.isEmpty ? nil : cached
        }
        if ThreatAnalyzer.isPrivateOrLocalIP(ip) {
            dnsCache[ip] = ""
            return nil
        }
        if !dnsInFlight.contains(ip) {
            dnsInFlight.insert(ip)
            Task.detached(priority: .utility) { [weak self] in
                let resolved = Self.blockingReverseDNS(ip: ip)
                await self?.storeDNSResult(ip: ip, hostname: resolved)
            }
        }
        return nil
    }

    private func storeDNSResult(ip: String, hostname: String?) {
        dnsCache[ip] = hostname ?? ""
        dnsInFlight.remove(ip)
    }

    nonisolated private static func blockingReverseDNS(ip: String) -> String? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        hints.ai_family = AF_UNSPEC
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(ip, nil, &hints, &res) == 0, let addrInfo = res else {
            return nil
        }
        defer { freeaddrinfo(res) }

        var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let status = getnameinfo(
            addrInfo.pointee.ai_addr,
            addrInfo.pointee.ai_addrlen,
            &hostBuffer,
            socklen_t(hostBuffer.count),
            nil,
            0,
            NI_NAMEREQD
        )
        return status == 0 ? String(cString: hostBuffer) : nil
    }

    /// Detects active VPN tunnel interfaces (utun, ipsec, ppp, wg) with assigned IP addresses.
    nonisolated static func detectVPNInterfaces() -> [VPNInterfaceInfo] {
        var interfaces: [VPNInterfaceInfo] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0

            if isUp,
               (name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") || name.hasPrefix("wg")),
               let addr = current.pointee.ifa_addr {
                let family = addr.pointee.sa_family
                if family == UInt8(AF_INET) {
                    var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostBuffer)
                        if !ip.hasPrefix("169.254.") {
                            interfaces.append(VPNInterfaceInfo(id: name, name: name, address: ip))
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return interfaces
    }

    /// Fetches current public IP and ISP/location info with fast multi-provider fallback.
    nonisolated static func fetchPublicIP() async -> PublicIPInfo? {
        if let url = URL(string: "https://ipinfo.io/json") {
            var request = URLRequest(url: url)
            request.timeoutInterval = 3.5
            request.cachePolicy = .reloadIgnoringLocalCacheData
            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse, http.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let ip = json["ip"] as? String {
                return PublicIPInfo(
                    ip: ip,
                    city: json["city"] as? String ?? "",
                    region: json["region"] as? String ?? "",
                    country: json["country"] as? String ?? "",
                    org: json["org"] as? String ?? ""
                )
            }
        }

        if let url = URL(string: "https://api.ipify.org?format=json") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 3.0
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (data, _) = try? await URLSession.shared.data(for: req),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let ip = json["ip"] as? String {
                return PublicIPInfo(ip: ip, city: "", region: "", country: "", org: "")
            }
        }

        if let url = URL(string: "https://icanhazip.com") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 3.0
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (data, _) = try? await URLSession.shared.data(for: req),
               let ip = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               FirewallManager.isValidIP(ip) {
                return PublicIPInfo(ip: ip, city: "", region: "", country: "", org: "")
            }
        }

        return nil
    }

    /// Runs a DNS Leak Test by reading macOS active resolvers and querying an EDNS resolver echo endpoint.
    nonisolated static func runDNSLeakTest(publicIPInfo: PublicIPInfo?, hasActiveVPN: Bool) async -> DNSLeakTestResult {
        // 1. Read configured DNS servers from scutil --dns
        let scutil = await ShellRunner.run("/usr/sbin/scutil", arguments: ["--dns"], timeout: 3.0)
        var servers: [String] = []
        var seen = Set<String>()
        for line in scutil.stdout.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("nameserver[") {
                if let colonIdx = trimmed.firstIndex(of: ":") {
                    let ip = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                    if FirewallManager.isValidIP(ip), seen.insert(ip).inserted {
                        servers.append(ip)
                    }
                }
            }
        }

        // 2. Query random subdomain on edns.ip-api.com to identify actual recursive DNS resolver
        let rand = UUID().uuidString.prefix(12).lowercased()
        var resolverIP: String? = nil
        var resolverGeo: String? = nil

        if let url = URL(string: "http://\(rand).edns.ip-api.com/json") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 5.0
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let dns = json["dns"] as? [String: Any] {
                resolverIP = dns["ip"] as? String
                resolverGeo = dns["geo"] as? String
            }
        }

        let hasLocalISPServer = servers.contains { ThreatAnalyzer.isPrivateOrLocalIP($0) }
        var isLeak = false
        let summary: String

        if let resIP = resolverIP, let resGeo = resolverGeo {
            if hasActiveVPN, let pubCountry = publicIPInfo?.country, !pubCountry.isEmpty {
                let matchesRegion = resGeo.localizedCaseInsensitiveContains(pubCountry)
                isLeak = !matchesRegion && hasLocalISPServer
                summary = isLeak
                    ? "Potential DNS Leak! Resolver (\(resIP) — \(resGeo)) differs from VPN exit (\(pubCountry)). Enable DNS Leak Protection."
                    : "DNS looks protected via \(resIP) (\(resGeo))."
            } else {
                summary = "Active DNS Resolver: \(resIP) (\(resGeo))."
            }
        } else {
            summary = servers.isEmpty
                ? "Could not reach DNS leak test server (network may be blocked by Kill Switch)."
                : "System DNS servers: \(servers.joined(separator: ", ")). External resolver probe unavailable."
        }

        return DNSLeakTestResult(
            timestamp: Date(),
            systemDNSServers: servers,
            resolverIP: resolverIP,
            resolverOrg: resolverGeo,
            resolverCountry: nil,
            isLeakSuspected: isLeak,
            summary: summary
        )
    }
}
