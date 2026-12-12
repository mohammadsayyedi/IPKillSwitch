import Foundation
import Darwin

struct FirewallConfig {
    let killSwitchActive: Bool
    let strictVPNOnly: Bool
    let activeVPNInterfaces: [String]
    let allowLAN: Bool
    let blockIPv6Leaks: Bool
    let preventDNSLeaks: Bool
    let allowedVPNEndpointIP: String
    let blockedEntries: Set<String> // IPs, CIDRs, resolved domain IPs, and optionally threat feed entries
}

enum FirewallManager {
    static let anchorName = "com.ipkillswitch"
    static let rulesFilePath = "/tmp/ipkillswitch.pf.conf"
    static let blocklistTablePath = "/tmp/ipkillswitch.blocklist.txt"

    /// Validates IPv4 or IPv6 strings strictly before inserting into pf rules.
    static func isValidIP(_ ip: String) -> Bool {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        var sin = sockaddr_in()
        if trimmed.withCString({ inet_pton(AF_INET, $0, &sin.sin_addr) }) == 1 {
            return true
        }
        var sin6 = sockaddr_in6()
        if trimmed.withCString({ inet_pton(AF_INET6, $0, &sin6.sin6_addr) }) == 1 {
            return true
        }
        return false
    }

    /// Validates an IPv4/IPv6 address OR CIDR range (e.g., 192.0.2.0/24 or 2001:db8::/32).
    static func isValidIPOrCIDR(_ entry: String) -> Bool {
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if !trimmed.contains("/") {
            return isValidIP(trimmed)
        }
        let parts = trimmed.split(separator: "/")
        guard parts.count == 2, let prefix = Int(parts[1]) else { return false }
        let ipPart = String(parts[0])
        var sin = sockaddr_in()
        if ipPart.withCString({ inet_pton(AF_INET, $0, &sin.sin_addr) }) == 1 {
            return (0...32).contains(prefix)
        }
        var sin6 = sockaddr_in6()
        if ipPart.withCString({ inet_pton(AF_INET6, $0, &sin6.sin6_addr) }) == 1 {
            return (0...128).contains(prefix)
        }
        return false
    }

    /// Validates a domain name (e.g. "malware.example.com").
    static func isValidDomain(_ domain: String) -> Bool {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.count >= 3, trimmed.count <= 253, trimmed.contains("."), !trimmed.contains(" ") else {
            return false
        }
        if isValidIPOrCIDR(trimmed) { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
            && !trimmed.hasPrefix(".") && !trimmed.hasSuffix(".")
            && !trimmed.hasPrefix("-") && !trimmed.hasSuffix("-")
    }

    /// Resolves a domain name to all IPv4/IPv6 addresses via `getaddrinfo`.
    static func resolveDomainToIPs(_ domain: String) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var hints = addrinfo()
                hints.ai_family = AF_UNSPEC
                hints.ai_socktype = SOCK_STREAM
                var res: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(domain, nil, &hints, &res) == 0, let first = res else {
                    continuation.resume(returning: [])
                    return
                }
                defer { freeaddrinfo(res) }

                var ips = Set<String>()
                var ptr: UnsafeMutablePointer<addrinfo>? = first
                while let curr = ptr {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(curr.pointee.ai_addr, curr.pointee.ai_addrlen, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: host)
                        if isValidIP(ip) {
                            ips.insert(ip)
                        }
                    }
                    ptr = curr.pointee.ai_next
                }
                continuation.resume(returning: Array(ips).sorted())
            }
        }
    }

    static func generateRules(config: FirewallConfig) -> String {
        var lines: [String] = [
            "# IPKillSwitch macOS Packet Filter Rules",
            "# Anchor: \(anchorName)",
            "set skip on lo0"
        ]

        let validBlocked = config.blockedEntries.filter { isValidIPOrCIDR($0) }
        if !validBlocked.isEmpty {
            lines.append("")
            lines.append("# Blocklist Table (\(validBlocked.count) IPs / CIDRs / Threat Feeds)")
            lines.append("table <ipkillswitch_blocklist> persist file \"\(blocklistTablePath)\"")
            lines.append("block drop out quick to <ipkillswitch_blocklist>")
            lines.append("block drop in quick from <ipkillswitch_blocklist>")
        }

        // IPv6 Leak Protection
        if config.blockIPv6Leaks {
            lines.append("")
            lines.append("# IPv6 Leak Protection")
            if config.allowLAN {
                lines.append("pass out quick inet6 to fe80::/10")
            }
            for vpn in config.activeVPNInterfaces where isValidInterfaceName(vpn) {
                lines.append("pass out quick on \(vpn) inet6 all")
            }
            lines.append("block drop out quick inet6 all")
        }

        // DNS Leak Protection (when VPN is active or Kill Switch is active)
        if config.preventDNSLeaks && (!config.activeVPNInterfaces.isEmpty || config.killSwitchActive) {
            lines.append("")
            lines.append("# DNS Leak Protection — Allow DNS only via VPN tunnel")
            for vpn in config.activeVPNInterfaces where isValidInterfaceName(vpn) {
                lines.append("pass out quick on \(vpn) proto { tcp udp } to any port { 53 853 }")
            }
            if config.allowLAN {
                lines.append("pass out quick proto { tcp udp } to 192.168.0.0/16 port 53")
                lines.append("pass out quick proto { tcp udp } to 10.0.0.0/8 port 53")
                lines.append("pass out quick proto { tcp udp } to 172.16.0.0/12 port 53")
            }
            lines.append("block drop out quick proto { tcp udp } to any port { 53 853 }")
        }

        // Strict Always-On VPN Lock OR Active Kill Switch
        if config.killSwitchActive {
            lines.append("")
            lines.append("# Kill Switch ACTIVE — Block all unauthorized outbound traffic")
            lines.append("block drop out all")
            lines.append("pass out quick proto udp from any port 68 to any port 67")
            lines.append("pass out quick proto udp from any port 67 to any port 68")

            if config.allowLAN {
                lines.append("pass out quick to 192.168.0.0/16")
                lines.append("pass out quick to 10.0.0.0/8")
                lines.append("pass out quick to 172.16.0.0/12")
                lines.append("pass out quick to fe80::/10")
            }

            let trimmedEndpoint = config.allowedVPNEndpointIP.trimmingCharacters(in: .whitespacesAndNewlines)
            if isValidIPOrCIDR(trimmedEndpoint) {
                lines.append("# Allow VPN Server Reconnection")
                lines.append("pass out quick to \(trimmedEndpoint)")
            }
        } else if config.strictVPNOnly {
            lines.append("")
            lines.append("# Strict Always-On VPN Binding — Zero-Leak Tunnel Lock")
            lines.append("block drop out all")
            lines.append("pass out quick proto udp from any port 68 to any port 67")
            lines.append("pass out quick proto udp from any port 67 to any port 68")

            for vpn in config.activeVPNInterfaces where isValidInterfaceName(vpn) {
                lines.append("pass out quick on \(vpn) all")
            }

            if config.allowLAN {
                lines.append("pass out quick to 192.168.0.0/16")
                lines.append("pass out quick to 10.0.0.0/8")
                lines.append("pass out quick to 172.16.0.0/12")
                lines.append("pass out quick to fe80::/10")
            }

            let trimmedEndpoint = config.allowedVPNEndpointIP.trimmingCharacters(in: .whitespacesAndNewlines)
            if isValidIPOrCIDR(trimmedEndpoint) {
                lines.append("# Allow VPN Server Handshake / Reconnect")
                lines.append("pass out quick to \(trimmedEndpoint)")
            }
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func isValidInterfaceName(_ name: String) -> Bool {
        let allowed = CharacterSet.alphanumerics
        return !name.isEmpty && name.count <= 16 && name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// Applies the generated PF rules using the passwordless helper if installed, or admin prompt fallback.
    static func applyRules(config: FirewallConfig) async -> Result<String, Error> {
        let validBlocked = config.blockedEntries.filter { isValidIPOrCIDR($0) }.sorted()
        let rulesText = generateRules(config: config)

        do {
            try validBlocked.joined(separator: "\n").write(toFile: blocklistTablePath, atomically: true, encoding: .utf8)
            try rulesText.write(toFile: rulesFilePath, atomically: true, encoding: .utf8)
        } catch {
            return .failure(error)
        }

        let hasAnyActiveRule = config.killSwitchActive
            || config.strictVPNOnly
            || config.blockIPv6Leaks
            || (config.preventDNSLeaks && !config.activeVPNInterfaces.isEmpty)
            || !validBlocked.isEmpty

        let action = hasAnyActiveRule ? "apply" : "flush"

        // Fast path: passwordless helper (instant, zero prompt)
        if let helperResult = await HelperManager.runHelper(action: action), helperResult.exitCode == 0 {
            return .success(hasAnyActiveRule ? "Firewall rules applied instantaneously via Helper." : "Firewall rules cleared via Helper.")
        }

        // Fallback: osascript administrator prompt
        let command: String
        if !hasAnyActiveRule {
            command = "/sbin/pfctl -a \(anchorName) -F all 2>/dev/null || true"
        } else {
            command = "/sbin/pfctl -e 2>/dev/null || true; /sbin/pfctl -a \(anchorName) -f \(rulesFilePath)"
        }

        let result = await ShellRunner.runPrivileged(command)
        if result.exitCode == 0 {
            return .success("Firewall rules applied successfully.")
        } else {
            let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let err = NSError(
                domain: "IPKillSwitch.Firewall",
                code: Int(result.exitCode),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Administrator authorization was cancelled or pfctl failed." : msg]
            )
            return .failure(err)
        }
    }

    /// Emergency restore: flushes the IPKillSwitch PF anchor completely.
    static func flushAllRules() async -> Result<String, Error> {
        if let helperResult = await HelperManager.runHelper(action: "flush"), helperResult.exitCode == 0 {
            return .success("All IPKillSwitch firewall rules flushed via Helper.")
        }

        let command = "/sbin/pfctl -a \(anchorName) -F all 2>/dev/null || true"
        let result = await ShellRunner.runPrivileged(command)
        if result.exitCode == 0 {
            return .success("All IPKillSwitch firewall rules flushed.")
        } else {
            let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(NSError(
                domain: "IPKillSwitch.Firewall",
                code: Int(result.exitCode),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Failed to flush rules." : msg]
            ))
        }
    }
}
