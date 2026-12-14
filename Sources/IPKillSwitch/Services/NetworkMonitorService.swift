import Foundation
import Darwin

struct ConnectionScanOutput {
    let connections: [NetworkConnection]
    let totalUploadRateBps: Double
    let totalDownloadRateBps: Double
}

actor NetworkMonitorService {
    private let signatureInspector = SignatureInspector()
    private let processForensics = ProcessForensics()

    private var dnsCache: [String: String] = [:]
    private var dnsInFlight: Set<String> = []

    private var geoCache: [String: IPGeoInfo] = [:]
    private var geoInFlight: Set<String> = []
    private var geoRequestsCount = 0

    // Tracks actual reconnection cycles (disappear -> reappear) for accurate beaconing
    private var previousActiveBeaconKeys: Set<String> = []
    private var beaconCycleCount: [String: Int] = [:] // "\(pid)-\(remoteIP)" -> reconnection cycles

    // Tracks previous nettop cumulative bytes + timestamp per PID for real-time KB/s calculation
    private var previousTrafficByPID: [Int32: (bytesIn: UInt64, bytesOut: UInt64, timestamp: Date)] = [:]

    /// Scans active outbound TCP/UDP connections on macOS with process forensics, real-time rates,
    /// code signatures, GeoIP, and threat analysis.
    func scanConnections(
        trustedProcesses: Set<String>,
        appRules: [String: AppFirewallRule],
        threatFeedIPs: Set<String>,
        blockedIPs: Set<String>
    ) async -> ConnectionScanOutput {
        async let lsofTask = ShellRunner.run("/usr/sbin/lsof", arguments: ["-i", "-n", "-P", "-F", "pcLnPT"], timeout: 5.0)
        async let nettopTask = fetchProcessTraffic()
        async let psTask = processForensics.captureProcessTable()

        let lsofResult = await lsofTask
        let trafficByPID = await nettopTask
        let psSnapshot = await psTask
        let now = Date()

        // Split exact IPs vs CIDRs once per scan for fast O(1) exact matching
        let threatExact = threatFeedIPs.filter { !$0.contains("/") }
        let threatCIDRs = Array(threatFeedIPs.filter { $0.contains("/") })
        let blockedExact = blockedIPs.filter { !$0.contains("/") }
        let blockedCIDRs = Array(blockedIPs.filter { $0.contains("/") })

        // Compute per-PID real-time bytes/sec rates
        var rateByPID: [Int32: (inBps: Double, outBps: Double)] = [:]
        var totalInBps: Double = 0
        var totalOutBps: Double = 0

        for (pid, curr) in trafficByPID {
            if let prev = previousTrafficByPID[pid] {
                let dt = now.timeIntervalSince(prev.timestamp)
                if dt > 0.2 {
                    let deltaIn = curr.bytesIn >= prev.bytesIn ? Double(curr.bytesIn - prev.bytesIn) : 0
                    let deltaOut = curr.bytesOut >= prev.bytesOut ? Double(curr.bytesOut - prev.bytesOut) : 0
                    let inRate = deltaIn / dt
                    let outRate = deltaOut / dt
                    rateByPID[pid] = (inRate, outRate)
                    totalInBps += inRate
                    totalOutBps += outRate
                }
            }
            previousTrafficByPID[pid] = (curr.bytesIn, curr.bytesOut, now)
        }
        // Prune dead PIDs from previousTrafficByPID
        let activePIDs = Set(trafficByPID.keys)
        previousTrafficByPID = previousTrafficByPID.filter { activePIDs.contains($0.key) }

        let rawEntries = parseLsofOutput(lsofResult.stdout)

        // Deduplicate entries
        var uniqueEntries: [RawLsofEntry] = []
        var seenIDs = Set<String>()
        for entry in rawEntries {
            let connID = "\(entry.pid)-\(entry.proto)-\(entry.remoteIP):\(entry.remotePort)"
            if seenIDs.insert(connID).inserted {
                uniqueEntries.append(entry)
            }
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

        // Inspect code signatures concurrently for all unique paths
        let inspector = self.signatureInspector
        var sigByPath: [String: CodeSignatureStatus] = [:]
        await withTaskGroup(of: (String, CodeSignatureStatus).self) { group in
            for path in uniquePaths {
                group.addTask {
                    let status = await inspector.signatureStatus(for: path)
                    return (path, status)
                }
            }
            for await (path, status) in group {
                sigByPath[path] = status
            }
        }

        // Inspect forensics per unique PID
        var forensicsByPID: [Int32: ProcessForensicInfo] = [:]
        for (pid, path) in pathByPID {
            forensicsByPID[pid] = await processForensics.inspect(pid: pid, executablePath: path, snapshot: psSnapshot)
        }

        // Update accurate reconnection-cycle beacon tracker
        var currentBeaconKeys = Set<String>()
        for entry in uniqueEntries {
            let key = "\(entry.pid)-\(entry.remoteIP)"
            currentBeaconKeys.insert(key)
            if !previousActiveBeaconKeys.contains(key) {
                // New appearance (or re-appearance after closing) -> increment cycle count
                beaconCycleCount[key] = (beaconCycleCount[key] ?? 0) + 1
            }
        }
        previousActiveBeaconKeys = currentBeaconKeys

        var results: [NetworkConnection] = []

        for entry in uniqueEntries {
            let connID = "\(entry.pid)-\(entry.proto)-\(entry.remoteIP):\(entry.remotePort)"
            let execPath = pathByPID[entry.pid] ?? entry.command
            let sigStatus = sigByPath[execPath] ?? .unknown
            let forensics = forensicsByPID[entry.pid]

            let beaconKey = "\(entry.pid)-\(entry.remoteIP)"
            let cycles = beaconCycleCount[beaconKey] ?? 1

            let traffic = trafficByPID[entry.pid] ?? (bytesIn: 0, bytesOut: 0)
            let rates = rateByPID[entry.pid] ?? (inBps: 0, outBps: 0)

            let hostname = getCachedHostnameOrResolveAsync(ip: entry.remoteIP)
            let geo = getCachedGeoOrResolveAsync(ip: entry.remoteIP)
            let appRule = appRules[entry.command]

            let assessment = ThreatAnalyzer.analyze(
                processName: entry.command,
                executablePath: execPath,
                remoteIP: entry.remoteIP,
                remotePort: entry.remotePort,
                remoteHostname: hostname,
                protocolType: entry.proto,
                bytesOut: traffic.bytesOut,
                bytesIn: traffic.bytesIn,
                bytesOutPerSec: rates.outBps,
                signatureStatus: sigStatus,
                forensics: forensics,
                beaconCount: cycles,
                trustedProcesses: trustedProcesses,
                appRule: appRule,
                threatExactIPs: threatExact,
                threatCIDRs: threatCIDRs,
                blockedExactIPs: blockedExact,
                blockedCIDRs: blockedCIDRs
            )

            let connection = NetworkConnection(
                id: connID,
                pid: entry.pid,
                processName: entry.command,
                executablePath: execPath,
                user: entry.user,
                protocolType: entry.proto,
                localEndpoint: entry.localEndpoint,
                remoteIP: entry.remoteIP,
                remotePort: entry.remotePort,
                remoteHostname: hostname,
                remoteGeo: geo,
                state: entry.state,
                bytesOut: traffic.bytesOut,
                bytesIn: traffic.bytesIn,
                bytesOutPerSec: rates.outBps,
                bytesInPerSec: rates.inBps,
                signatureStatus: sigStatus,
                forensics: forensics,
                threatScore: assessment.score,
                threatLevel: assessment.level,
                threatReasons: assessment.reasons,
                beaconCount: cycles,
                lastSeen: now
            )
            results.append(connection)
        }

        let sorted = results.sorted {
            if $0.threatScore != $1.threatScore {
                return $0.threatScore > $1.threatScore
            }
            if $0.bytesOutPerSec != $1.bytesOutPerSec {
                return $0.bytesOutPerSec > $1.bytesOutPerSec
            }
            if $0.bytesOut != $1.bytesOut {
                return $0.bytesOut > $1.bytesOut
            }
            return $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending
        }

        return ConnectionScanOutput(
            connections: sorted,
            totalUploadRateBps: totalOutBps,
            totalDownloadRateBps: totalInBps
        )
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

    /// Returns cached reverse DNS immediately and triggers a background lookup if not yet cached.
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

    /// Lightweight rate-limited GeoIP/ASN lookup for external IPs (cached per IP).
    private func getCachedGeoOrResolveAsync(ip: String) -> IPGeoInfo? {
        if let cached = geoCache[ip] {
            return cached.countryCode.isEmpty && cached.org.isEmpty ? nil : cached
        }
        if ThreatAnalyzer.isPrivateOrLocalIP(ip) { return nil }
        // Cap automatic lookups per session to stay friendly with free GeoIP endpoints
        guard geoRequestsCount < 60, !geoInFlight.contains(ip) else { return nil }
        geoInFlight.insert(ip)
        geoRequestsCount += 1

        Task.detached(priority: .background) { [weak self] in
            let info = await Self.fetchGeoIP(ip: ip)
            await self?.storeGeoResult(ip: ip, info: info)
        }
        return nil
    }

    private func storeGeoResult(ip: String, info: IPGeoInfo?) {
        geoCache[ip] = info ?? IPGeoInfo(ip: ip, countryCode: "", country: "", org: "")
        geoInFlight.remove(ip)
    }

    nonisolated private static func fetchGeoIP(ip: String) async -> IPGeoInfo? {
        guard let url = URL(string: "https://ipwho.is/\(ip)") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.0
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["success"] as? Bool) == true else {
            return nil
        }
        let cc = json["country_code"] as? String ?? ""
        let country = json["country"] as? String ?? ""
        let conn = json["connection"] as? [String: Any]
        let org = (conn?["org"] as? String) ?? (conn?["isp"] as? String) ?? ""
        return IPGeoInfo(ip: ip, countryCode: cc, country: country, org: org)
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
        // Provider 1: ipinfo.io (gives IP + city/country/org)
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

        // Provider 2: api.ipify.org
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

        // Provider 3: icanhazip.com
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
}
