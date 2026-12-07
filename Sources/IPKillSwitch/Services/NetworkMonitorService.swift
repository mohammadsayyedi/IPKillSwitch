import Foundation
import Darwin

actor NetworkMonitorService {
    private let signatureInspector = SignatureInspector()
    private var dnsCache: [String: String] = [:]
    private var beaconTracker: [String: Int] = [:] // "\(pid)-\(remoteIP)" -> seen count

    /// Scans active outbound TCP/UDP connections on macOS with process, bytes, signature, and threat analysis.
    func scanConnections(
        trustedProcesses: Set<String>,
        threatFeedIPs: Set<String>,
        blockedIPs: Set<String>
    ) async -> [NetworkConnection] {
        async let lsofTask = ShellRunner.run("/usr/sbin/lsof", arguments: ["-i", "-n", "-P", "-F", "pcLnPT"], timeout: 6.0)
        async let nettopTask = fetchProcessTraffic()

        let lsofResult = await lsofTask
        let trafficByPID = await nettopTask

        let rawEntries = parseLsofOutput(lsofResult.stdout)
        var results: [NetworkConnection] = []
        var seenIDs = Set<String>()
        let now = Date()

        for entry in rawEntries {
            let connID = "\(entry.pid)-\(entry.proto)-\(entry.remoteIP):\(entry.remotePort)"
            guard !seenIDs.contains(connID) else { continue }
            seenIDs.insert(connID)

            let execPath = await signatureInspector.inspectPath(for: entry.pid, fallbackName: entry.command)
            let sigStatus = await signatureInspector.signatureStatus(for: execPath)

            let beaconKey = "\(entry.pid)-\(entry.remoteIP)"
            let count = (beaconTracker[beaconKey] ?? 0) + 1
            beaconTracker[beaconKey] = count

            let traffic = trafficByPID[entry.pid] ?? (bytesIn: 0, bytesOut: 0)
            let hostname = await resolveHostnameCached(ip: entry.remoteIP)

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
                user: entry.user,
                protocolType: entry.proto,
                localEndpoint: entry.localEndpoint,
                remoteIP: entry.remoteIP,
                remotePort: entry.remotePort,
                remoteHostname: hostname,
                state: entry.state,
                bytesOut: traffic.bytesOut,
                bytesIn: traffic.bytesIn,
                signatureStatus: sigStatus,
                threatScore: assessment.score,
                threatLevel: assessment.level,
                threatReasons: assessment.reasons,
                beaconCount: count,
                lastSeen: now
            )
            results.append(connection)
        }

        // Sort highest threat first, then highest outbound bytes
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

            // Parse IPv4 or [IPv6]:port
            guard let (remoteIP, remotePort) = parseHostPort(remote) else { return }
            // Skip pure loopback listeners unless interesting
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
                // New file descriptor starts or protocol field
                currentProto = value
            case "n":
                // Flush previous socket if another 'n' appears under same PID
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
            // IPv6: [2606:4700::1]:443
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
            timeout: 5.0
        )
        guard result.exitCode == 0 else { return [:] }

        var map: [Int32: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
        for line in result.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let cols = line.split(separator: ",", omittingEmptySubsequences: false)
            guard cols.count >= 3 else { continue }
            // First column format: "ProcessName.1234"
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

    private func resolveHostnameCached(ip: String) async -> String? {
        if let cached = dnsCache[ip] {
            return cached.isEmpty ? nil : cached
        }
        if ThreatAnalyzer.isPrivateOrLocalIP(ip) {
            dnsCache[ip] = ""
            return nil
        }
        // Perform non-blocking reverse DNS with short timeout fallback
        let resolved: String? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var hints = addrinfo()
                hints.ai_flags = AI_NUMERICHOST
                hints.ai_family = AF_UNSPEC
                var res: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(ip, nil, &hints, &res) == 0, let addrInfo = res else {
                    continuation.resume(returning: nil)
                    return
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
                if status == 0 {
                    continuation.resume(returning: String(cString: hostBuffer))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
        dnsCache[ip] = resolved ?? ""
        return resolved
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

    /// Fetches current public IP and ISP/location info.
    nonisolated static func fetchPublicIP() async -> PublicIPInfo? {
        guard let url = URL(string: "https://ipinfo.io/json") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5.0
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let ip = json["ip"] as? String {
                return PublicIPInfo(
                    ip: ip,
                    city: json["city"] as? String ?? "",
                    region: json["region"] as? String ?? "",
                    country: json["country"] as? String ?? "",
                    org: json["org"] as? String ?? ""
                )
            }
        } catch {
            // Fallback to ipify
            if let fallbackURL = URL(string: "https://api.ipify.org?format=json") {
                var req = URLRequest(url: fallbackURL)
                req.timeoutInterval = 4.0
                if let (data, _) = try? await URLSession.shared.data(for: req),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let ip = json["ip"] as? String {
                    return PublicIPInfo(ip: ip, city: "", region: "", country: "", org: "")
                }
            }
        }
        return nil
    }
}
