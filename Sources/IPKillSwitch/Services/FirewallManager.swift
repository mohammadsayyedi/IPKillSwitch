import Foundation

enum FirewallManager {
    static let anchorName = "com.ipkillswitch"
    static let rulesFilePath = "/tmp/ipkillswitch.pf.conf"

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

    static func generateRules(
        killSwitchActive: Bool,
        allowLAN: Bool,
        allowedVPNEndpointIP: String,
        blockedIPs: Set<String>,
        blockIPv6: Bool = false
    ) -> String {
        var lines: [String] = [
            "# IPKillSwitch macOS Packet Filter Rules",
            "# Anchor: \(anchorName)",
            "set skip on lo0"
        ]

        if blockIPv6 {
            lines.append("")
            lines.append("# IPv6 Leak Protection — Block non-loopback IPv6 traffic")
            lines.append("block drop out quick inet6 all")
            lines.append("block drop in quick inet6 all")
        }

        // Always block explicitly blocked malicious IPs first (quick)
        let validBlocked = blockedIPs.filter { isValidIP($0) }.sorted()
        if !validBlocked.isEmpty {
            lines.append("")
            lines.append("# Blocked Malicious / Threat IPs")
            for ip in validBlocked {
                lines.append("block drop out quick to \(ip)")
                lines.append("block drop in quick from \(ip)")
            }
        }

        if killSwitchActive {
            lines.append("")
            lines.append("# Kill Switch Active — Block all unauthorized outbound traffic")
            lines.append("block drop out all")
            lines.append("pass out quick proto udp from any port 68 to any port 67")
            lines.append("pass out quick proto udp from any port 67 to any port 68")

            if allowLAN {
                lines.append("pass out quick to 192.168.0.0/16")
                lines.append("pass out quick to 10.0.0.0/8")
                lines.append("pass out quick to 172.16.0.0/12")
                lines.append("pass out quick to fe80::/10")
            }

            let trimmedEndpoint = allowedVPNEndpointIP.trimmingCharacters(in: .whitespacesAndNewlines)
            if isValidIP(trimmedEndpoint) {
                lines.append("# Allow VPN Server Reconnection")
                lines.append("pass out quick to \(trimmedEndpoint)")
            }
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Applies the generated PF rules via administrator prompt.
    static func applyRules(
        killSwitchActive: Bool,
        allowLAN: Bool,
        allowedVPNEndpointIP: String,
        blockedIPs: Set<String>,
        blockIPv6: Bool = false
    ) async -> Result<String, Error> {
        let rulesText = generateRules(
            killSwitchActive: killSwitchActive,
            allowLAN: allowLAN,
            allowedVPNEndpointIP: allowedVPNEndpointIP,
            blockedIPs: blockedIPs,
            blockIPv6: blockIPv6
        )

        do {
            try rulesText.write(toFile: rulesFilePath, atomically: true, encoding: .utf8)
        } catch {
            return .failure(error)
        }

        // Ensure anchor is loaded into pf and enable pf if needed
        let command: String
        if !killSwitchActive && !blockIPv6 && blockedIPs.filter({ isValidIP($0) }).isEmpty {
            command = "/sbin/pfctl -a \(anchorName) -F all 2>/dev/null || true"
        } else {
            command = """
            /sbin/pfctl -e 2>/dev/null || true; \
            /sbin/pfctl -a \(anchorName) -f \(rulesFilePath)
            """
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
