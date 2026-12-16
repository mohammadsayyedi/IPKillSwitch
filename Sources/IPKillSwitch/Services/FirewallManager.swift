import Foundation

public enum FirewallManager {
    public static let anchorName = "com.ipkillswitch"
    public static let rulesFilePath = "/tmp/ipkillswitch.pf.conf"
    public static let mainRulesFilePath = "/tmp/ipkillswitch.main.pf.conf"
    public static let helperScriptPath = "/usr/local/libexec/ipkillswitch-pf"
    public static let sudoersFilePath = "/etc/sudoers.d/ipkillswitch"

    private static let cachedBasePFConf: String = (try? String(contentsOfFile: "/etc/pf.conf", encoding: .utf8)) ?? ""

    /// Validates IPv4 or IPv6 strings strictly before inserting into pf rules.
    public static func isValidIP(_ ip: String) -> Bool {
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

    /// Generates valid PF rules for the `com.ipkillswitch` anchor.
    /// Note: Global options like `set skip` are invalid inside PF anchors, so loopback is
    /// permitted via an explicit `pass quick on lo0 all` rule instead.
    public static func generateRules(
        killSwitchActive: Bool,
        allowLAN: Bool,
        allowedVPNEndpointIP: String,
        blockedIPs: Set<String>
    ) -> String {
        var lines: [String] = [
            "# IPKillSwitch macOS Packet Filter Rules",
            "# Anchor: \(anchorName)",
            "pass quick on lo0 all"
        ]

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
            lines.append("# Kill Switch Active — Allow only essential exceptions, block all other outbound traffic")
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

            lines.append("# Drop all remaining outbound traffic (IPv4 & IPv6)")
            lines.append("block drop out quick all")
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Generates a main PF configuration file that preserves `/etc/pf.conf` (including `com.apple/*`)
    /// and attaches + loads the `com.ipkillswitch` anchor so PF actually evaluates its rules.
    public static func generateMainConfig(
        basePFConf: String,
        anchorFilePath: String = rulesFilePath
    ) -> String {
        let trimmedBase = basePFConf.trimmingCharacters(in: .newlines)
        let anchorLine = "anchor \"\(anchorName)\""
        let loadLine = "load anchor \"\(anchorName)\" from \"\(anchorFilePath)\""

        if trimmedBase.contains(anchorLine) && trimmedBase.contains(loadLine) {
            return trimmedBase + "\n"
        }

        return """
        \(trimmedBase)

        # IPKillSwitch Managed Anchor
        \(anchorLine)
        \(loadLine)
        """
        + "\n"
    }

    /// Checks whether the passwordless `ipkillswitch-pf` helper is installed and usable via `sudo -n`.
    public static func isPasswordlessPFEnabled() async -> Bool {
        guard FileManager.default.isExecutableFile(atPath: helperScriptPath) else {
            return false
        }
        let result = await ShellRunner.run(
            "/usr/bin/sudo",
            arguments: ["-n", helperScriptPath, "status"],
            timeout: 3.0
        )
        return result.exitCode == 0
    }

    /// Installs a minimal, root-owned helper script and scoped `/etc/sudoers.d/ipkillswitch` rule
    /// so auto-triggering the Kill Switch works instantaneously without a password prompt.
    public static func installPasswordlessHelper() async -> Result<String, Error> {
        let username = NSUserName()
        // Validate username strictly before writing sudoers
        let allowedChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        guard !username.isEmpty, username.unicodeScalars.allSatisfy({ allowedChars.contains($0) }) else {
            return .failure(NSError(
                domain: "IPKillSwitch.Firewall",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid username for sudoers configuration."]
            ))
        }

        let helperScript = """
        #!/bin/sh
        set -e
        case "$1" in
          status)
            exit 0
            ;;
          apply)
            /sbin/pfctl -f \(mainRulesFilePath)
            /sbin/pfctl -e 2>/dev/null || true
            ;;
          apply-kill)
            /sbin/pfctl -f \(mainRulesFilePath)
            /sbin/pfctl -e 2>/dev/null || true
            /sbin/pfctl -F states 2>/dev/null || true
            ;;
          flush)
            /sbin/pfctl -a \(anchorName) -F all 2>/dev/null || true
            /sbin/pfctl -f /etc/pf.conf 2>/dev/null || true
            ;;
          *)
            echo "Unknown action" >&2
            exit 1
            ;;
        esac
        """

        let sudoersContent = "\(username) ALL=(root) NOPASSWD: \(helperScriptPath)\n"
        let tmpHelper = "/tmp/ipkillswitch-pf.tmp"
        let tmpSudoers = "/tmp/ipkillswitch.sudoers.tmp"

        do {
            try helperScript.write(toFile: tmpHelper, atomically: true, encoding: .utf8)
            try sudoersContent.write(toFile: tmpSudoers, atomically: true, encoding: .utf8)
        } catch {
            return .failure(error)
        }

        let installCmd = """
        /bin/mkdir -p /usr/local/libexec && \
        /bin/mv \(tmpHelper) \(helperScriptPath) && \
        /usr/sbin/chown root:wheel \(helperScriptPath) && \
        /bin/chmod 0755 \(helperScriptPath) && \
        /usr/sbin/visudo -cf \(tmpSudoers) && \
        /bin/mv \(tmpSudoers) \(sudoersFilePath) && \
        /usr/sbin/chown root:wheel \(sudoersFilePath) && \
        /bin/chmod 0440 \(sudoersFilePath)
        """

        let result = await ShellRunner.runPrivileged(installCmd)
        if result.exitCode == 0 {
            return .success("Instant passwordless Kill Switch helper installed.")
        } else {
            try? FileManager.default.removeItem(atPath: tmpHelper)
            try? FileManager.default.removeItem(atPath: tmpSudoers)
            let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(NSError(
                domain: "IPKillSwitch.Firewall",
                code: Int(result.exitCode),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Failed to install passwordless helper." : msg]
            ))
        }
    }

    /// Removes the passwordless helper script and sudoers rule.
    public static func uninstallPasswordlessHelper() async -> Result<String, Error> {
        let cmd = "/bin/rm -f \(helperScriptPath) \(sudoersFilePath)"
        let result = await ShellRunner.runPrivileged(cmd)
        if result.exitCode == 0 {
            return .success("Passwordless helper removed.")
        } else {
            let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(NSError(
                domain: "IPKillSwitch.Firewall",
                code: Int(result.exitCode),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Failed to remove passwordless helper." : msg]
            ))
        }
    }

    /// Applies the generated PF rules. Uses the passwordless helper if installed, otherwise prompts for admin privileges.
    public static func applyRules(
        killSwitchActive: Bool,
        allowLAN: Bool,
        allowedVPNEndpointIP: String,
        blockedIPs: Set<String>
    ) async -> Result<String, Error> {
        let startTime = CFAbsoluteTimeGetCurrent()
        let rulesText = generateRules(
            killSwitchActive: killSwitchActive,
            allowLAN: allowLAN,
            allowedVPNEndpointIP: allowedVPNEndpointIP,
            blockedIPs: blockedIPs
        )

        let mainConfigText = generateMainConfig(basePFConf: cachedBasePFConf, anchorFilePath: rulesFilePath)

        do {
            try rulesText.write(toFile: rulesFilePath, atomically: true, encoding: .utf8)
            try mainConfigText.write(toFile: mainRulesFilePath, atomically: true, encoding: .utf8)
        } catch {
            return .failure(error)
        }

        let isResetToDefault = !killSwitchActive && blockedIPs.filter({ isValidIP($0) }).isEmpty
        let helperAction = isResetToDefault ? "flush" : (killSwitchActive ? "apply-kill" : "apply")

        var result: ShellResult?
        // Hot path: call passwordless helper directly without an extra `status` subprocess (~40-60ms total)
        if FileManager.default.isExecutableFile(atPath: helperScriptPath) {
            let fastResult = await ShellRunner.run(
                "/usr/bin/sudo",
                arguments: ["-n", helperScriptPath, helperAction],
                timeout: 5.0
            )
            if fastResult.exitCode == 0 {
                result = fastResult
            }
        }

        if result == nil {
            let command: String
            if isResetToDefault {
                command = """
                /sbin/pfctl -a \(anchorName) -F all 2>/dev/null || true; \
                /sbin/pfctl -f /etc/pf.conf 2>/dev/null || true
                """
            } else if killSwitchActive {
                command = """
                /sbin/pfctl -f \(mainRulesFilePath) && \
                (/sbin/pfctl -e 2>/dev/null || true) && \
                (/sbin/pfctl -F states 2>/dev/null || true)
                """
            } else {
                command = """
                /sbin/pfctl -f \(mainRulesFilePath) && \
                (/sbin/pfctl -e 2>/dev/null || true)
                """
            }
            result = await ShellRunner.runPrivileged(command)
        }

        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - startTime) * 1000)
        if let finalResult = result, finalResult.exitCode == 0 {
            return .success(killSwitchActive
                ? "Kill Switch PF rules loaded and active states flushed in \(elapsedMs) ms."
                : "Firewall rules applied in \(elapsedMs) ms.")
        } else {
            let msg = (result?.stderr ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let err = NSError(
                domain: "IPKillSwitch.Firewall",
                code: Int(result?.exitCode ?? -1),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Administrator authorization was cancelled or pfctl failed." : msg]
            )
            return .failure(err)
        }
    }

    /// Emergency restore: flushes the IPKillSwitch PF anchor and reloads `/etc/pf.conf`.
    public static func flushAllRules() async -> Result<String, Error> {
        var result: ShellResult?
        if FileManager.default.isExecutableFile(atPath: helperScriptPath) {
            let fastResult = await ShellRunner.run(
                "/usr/bin/sudo",
                arguments: ["-n", helperScriptPath, "flush"],
                timeout: 5.0
            )
            if fastResult.exitCode == 0 {
                result = fastResult
            }
        }
        if result == nil {
            let command = """
            /sbin/pfctl -a \(anchorName) -F all 2>/dev/null || true; \
            /sbin/pfctl -f /etc/pf.conf 2>/dev/null || true
            """
            result = await ShellRunner.runPrivileged(command)
        }

        if let finalResult = result, finalResult.exitCode == 0 {
            return .success("All IPKillSwitch firewall rules flushed and default PF restored.")
        } else {
            let msg = (result?.stderr ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(NSError(
                domain: "IPKillSwitch.Firewall",
                code: Int(result?.exitCode ?? -1),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Failed to flush rules." : msg]
            ))
        }
    }
}
