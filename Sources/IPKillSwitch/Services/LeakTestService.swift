import Foundation

/// Runs a built-in IPv4, IPv6, and DNS leak check.
enum LeakTestService {
    static func runLeakTest(vpnInterfaces: [VPNInterfaceInfo]) async -> LeakTestReport {
        async let ipv4Task = NetworkMonitorService.fetchPublicIP()
        async let ipv6Task = fetchIPv6Address()
        async let dnsTask = fetchSystemDNSServers()

        let ipv4Info = await ipv4Task
        let ipv6Addr = await ipv6Task
        let dnsServers = await dnsTask

        let vpnActive = !vpnInterfaces.isEmpty
        let ipv6Exposed = ipv6Addr != nil

        // Heuristic DNS leak check:
        // If VPN is active and system DNS includes public IPv4 resolvers outside common private/tunnel ranges
        // or if VPN is inactive and DNS is exposed, warn the user.
        let hasExternalDNS = dnsServers.contains { server in
            !ThreatAnalyzer.isPrivateOrLocalIP(server)
        }
        let dnsLeakWarning: Bool
        if !vpnActive {
            dnsLeakWarning = !dnsServers.isEmpty
        } else {
            // When VPN is active, having multiple external resolvers alongside non-tunnel DNS is a potential leak indicator
            dnsLeakWarning = dnsServers.isEmpty ? false : (hasExternalDNS && dnsServers.count > 2)
        }

        var issues: [String] = []
        if !vpnActive {
            issues.append("No active VPN tunnel")
        }
        if ipv6Exposed {
            issues.append("IPv6 reachable (\(ipv6Addr ?? ""))")
        }
        if dnsLeakWarning {
            issues.append("Potential DNS leak (\(dnsServers.prefix(3).joined(separator: ", ")))")
        }

        let summary = issues.isEmpty
            ? "No IPv6 or obvious DNS leaks detected. Traffic appears protected."
            : "Warnings: " + issues.joined(separator: " • ")

        return LeakTestReport(
            testedAt: Date(),
            ipv4Address: ipv4Info?.ip,
            ipv6Exposed: ipv6Exposed,
            ipv6Address: ipv6Addr,
            dnsServers: dnsServers,
            dnsLeakWarning: dnsLeakWarning,
            vpnActive: vpnActive,
            summary: summary
        )
    }

    private static func fetchIPv6Address() async -> String? {
        guard let url = URL(string: "https://api6.ipify.org?format=json") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.0
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ip = json["ip"] as? String,
              ip.contains(":") else {
            return nil
        }
        return ip
    }

    private static func fetchSystemDNSServers() async -> [String] {
        let result = await ShellRunner.run("/usr/sbin/scutil", arguments: ["--dns"], timeout: 4.0)
        guard result.exitCode == 0 else { return [] }

        var servers: [String] = []
        var seen = Set<String>()
        for line in result.stdout.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("nameserver[") {
                if let colonIdx = trimmed.firstIndex(of: ":") {
                    let ip = trimmed[trimmed.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
                    if FirewallManager.isValidIP(ip), seen.insert(ip).inserted {
                        servers.append(ip)
                    }
                }
            }
        }
        return servers
    }
}
