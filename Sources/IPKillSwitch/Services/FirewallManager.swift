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

    /// Validates either a single IPv4/IPv6 address or a CIDR subnet (e.g. 185.220.0.0/16 or 2001:db8::/32).
    static func isValidIPOrCIDR(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains("/") {
            return isValidIP(trimmed)
        }
        let parts = trimmed.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let base = String(parts[0])
        guard let prefix = Int(parts[1]) else { return false }

        var sin = sockaddr_in()
        if base.withCString({ inet_pton(AF_INET, $0, &sin.sin_addr) }) == 1 {
            return (0...32).contains(prefix)
        }
        var sin6 = sockaddr_in6()
        if base.withCString({ inet_pton(AF_INET6, $0, &sin6.sin6_addr) }) == 1 {
            return (0...128).contains(prefix)
        }
        return false
    }

    /// Checks whether a given IPv4 address falls inside an IPv4 CIDR range.
    static func ipMatchesCIDR(ip: String, cidr: String) -> Bool {
        guard cidr.contains("/") else { return ip == cidr }
        let parts = cidr.split(separator: "/")
        guard parts.count == 2, let prefix = Int(parts[1]), (0...32).contains(prefix) else { return false }
        guard let ipVal = ipv4ToUInt32(ip), let netVal = ipv4ToUInt32(String(parts[0])) else { return false }
        if prefix == 0 { return true }
        let mask: UInt32 = ~UInt32(0) << (32 - prefix)
        return (ipVal & mask) == (netVal & mask)
    }

    private static func ipv4ToUInt32(_ ip: String) -> UInt32? {
        var addr = in_addr()
        guard ip.withCString({ inet_pton(AF_INET, $0, &addr) }) == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)
    }

    static func generateRules(
        killSwitchActive: Bool,
        mode: KillSwitchMode,
        allowLAN: Bool,
        blockIPv6Leaks: Bool,
        blockNonVPNDNS: Bool,
        vpnInterfaces: [VPNInterfaceInfo],
        allowedVPNEndpointIP: String,
        blockedIPs: Set<String>
    ) -> String {
        var lines: [String] = [
            "# IPKillSwitch v2.0 macOS Packet Filter Rules",
            "# Anchor: \(anchorName)",
            "set skip on lo0"
        ]

        // 1. Always block explicitly blocked malicious IPs / CIDRs first (quick)
        let validBlocked = blockedIPs.filter { isValidIPOrCIDR($0) }.sorted()
        if !validBlocked.isEmpty {
            lines.append("")
            lines.append("# Blocked Malicious / Threat IPs & CIDRs")
            for target in validBlocked {
                lines.append("block drop out quick to \(target)")
                lines.append("block drop in quick from \(target)")
            }
        }

        // 2. Optional IPv6 Leak Protection (even when Strict VPN-Only is active)
        if killSwitchActive && blockIPv6Leaks {
            lines.append("")
            lines.append("# IPv6 Leak Protection")
            lines.append("block drop out quick inet6 all")
            lines.append("block drop in quick inet6 all")
        }

        if killSwitchActive {
            lines.append("")
            switch mode {
            case .fullBlock:
                lines.append("# Kill Switch Active (Full Block) — Block all unauthorized outbound traffic")
                lines.append("block drop out all")
                lines.append("pass out quick proto udp from any port 68 to any port 67")
                lines.append("pass out quick proto udp from any port 67 to any port 68")

                if allowLAN {
                    lines.append("pass out quick to 192.168.0.0/16")
                    lines.append("pass out quick to 10.0.0.0/8")
                    lines.append("pass out quick to 172.16.0.0/12")
                    if !blockIPv6Leaks {
                        lines.append("pass out quick to fe80::/10")
                    }
                }

                let trimmedEndpoint = allowedVPNEndpointIP.trimmingCharacters(in: .whitespacesAndNewlines)
                if isValidIPOrCIDR(trimmedEndpoint) {
                    lines.append("# Allow VPN Server Reconnection")
                    lines.append("pass out quick to \(trimmedEndpoint)")
                }

            case .strictVPNOnly:
                lines.append("# Kill Switch Active (Strict VPN-Only) — Allow traffic ONLY via VPN tunnel")
                lines.append("block drop out all")
                lines.append("pass out quick proto udp from any port 68 to any port 67")
                lines.append("pass out quick proto udp from any port 67 to any port 68")

                if !vpnInterfaces.isEmpty {
                    lines.append("# Allow outbound traffic on active VPN interfaces")
                    for iface in vpnInterfaces {
                        // Validate interface name strictly (e.g. utun3, wg0)
                        if iface.name.range(of: "^[a-zA-Z0-9]+$", options: .regularExpression) != nil {
                            lines.append("pass out quick on \(iface.name) all")
                        }
                    }
                } else {
                    lines.append("# No active VPN interface detected — all non-VPN traffic remains blocked")
                }

                if blockNonVPNDNS {
                    lines.append("# Block DNS leaks outside VPN tunnel (port 53 & DoT 853)")
                    lines.append("block drop out quick proto { tcp udp } to any port { 53 853 }")
                }

                if allowLAN {
                    lines.append("# Allow Local Network (LAN)")
                    lines.append("pass out quick to 192.168.0.0/16")
                    lines.append("pass out quick to 10.0.0.0/8")
                    lines.append("pass out quick to 172.16.0.0/12")
                    if !blockIPv6Leaks {
                        lines.append("pass out quick to fe80::/10")
                    }
                }

                let trimmedEndpoint = allowedVPNEndpointIP.trimmingCharacters(in: .whitespacesAndNewlines)
                if isValidIPOrCIDR(trimmedEndpoint) {
                    lines.append("# Allow VPN Server Reconnection")
                    lines.append("pass out quick to \(trimmedEndpoint)")
                }
            }
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Applies the generated PF rules using the passwordless helper if installed,
    /// or via administrator prompt otherwise.
    static func applyRules(
        killSwitchActive: Bool,
        mode: KillSwitchMode,
        allowLAN: Bool,
        blockIPv6Leaks: Bool,
        blockNonVPNDNS: Bool,
        vpnInterfaces: [VPNInterfaceInfo],
        allowedVPNEndpointIP: String,
        blockedIPs: Set<String>
    ) async -> Result<String, Error> {
        let rulesText = generateRules(
            killSwitchActive: killSwitchActive,
            mode: mode,
            allowLAN: allowLAN,
            blockIPv6Leaks: blockIPv6Leaks,
            blockNonVPNDNS: blockNonVPNDNS,
            vpnInterfaces: vpnInterfaces,
            allowedVPNEndpointIP: allowedVPNEndpointIP,
            blockedIPs: blockedIPs
        )

        do {
            try rulesText.write(toFile: rulesFilePath, atomically: true, encoding: .utf8)
        } catch {
            return .failure(error)
        }

        let shouldFlushOnly = !killSwitchActive && blockedIPs.filter({ isValidIPOrCIDR($0) }).isEmpty

        // Fast path: use installed passwordless helper if available
        if HelperService.isInstalled {
            let helperResult = await HelperService.runHelper(arguments: [shouldFlushOnly ? "flush" : "apply"])
            if helperResult.exitCode == 0 {
                return .success(shouldFlushOnly ? "Firewall rules cleared (instant helper)." : "Firewall rules applied instantaneously via helper.")
            }
        }

        // Fallback path: privileged osascript prompt (also ensures anchor is referenced in /etc/pf.conf)
        let command: String
        if shouldFlushOnly {
            command = "/sbin/pfctl -a \(anchorName) -F all 2>/dev/null || true"
        } else {
            command = """
            if ! /usr/bin/grep -q 'anchor "\(anchorName)"' /etc/pf.conf 2>/dev/null; then \
              /bin/cp /etc/pf.conf /etc/pf.conf.ipkillswitch.bak 2>/dev/null || true; \
              /bin/echo '' >> /etc/pf.conf; \
              /bin/echo 'anchor "\(anchorName)"' >> /etc/pf.conf; \
              /sbin/pfctl -f /etc/pf.conf 2>/dev/null || true; \
            fi; \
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
        if HelperService.isInstalled {
            let helperResult = await HelperService.runHelper(arguments: ["flush"])
            if helperResult.exitCode == 0 {
                return .success("All IPKillSwitch firewall rules flushed instantaneously.")
            }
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
