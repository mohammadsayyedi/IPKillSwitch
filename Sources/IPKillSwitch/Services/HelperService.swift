import Foundation

/// Manages an optional scoped privileged helper script + sudoers rule so `pfctl`
/// can apply or flush IPKillSwitch firewall rules instantaneously without prompting
/// for an administrator password every time (essential for unattended Auto-Protect).
enum HelperService {
    static let supportDir = "/Library/Application Support/IPKillSwitch"
    static let helperScriptPath = "/Library/Application Support/IPKillSwitch/pf-helper.sh"
    static let sudoersPath = "/etc/sudoers.d/ipkillswitch"

    static var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: helperScriptPath) &&
        FileManager.default.fileExists(atPath: sudoersPath)
    }

    /// Runs the installed helper script via `sudo -n` (non-interactive, zero password prompt).
    static func runHelper(arguments: [String]) async -> ShellResult {
        await ShellRunner.run("/usr/bin/sudo", arguments: ["-n", helperScriptPath] + arguments, timeout: 8.0)
    }

    /// Installs the root-owned helper script and scoped sudoers rule (requires one-time admin approval).
    static func install() async -> Result<String, Error> {
        let username = NSUserName()
        // Validate username to avoid shell injection
        guard username.range(of: "^[a-zA-Z0-9._-]+$", options: .regularExpression) != nil else {
            return .failure(NSError(domain: "IPKillSwitch.Helper", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid username."]))
        }

        let helperScript = """
        #!/bin/bash
        set -euo pipefail
        ANCHOR="com.ipkillswitch"
        RULES_FILE="/tmp/ipkillswitch.pf.conf"
        PF_CONF="/etc/pf.conf"

        ensure_anchor_loaded() {
          if ! /usr/bin/grep -q "anchor \\"${ANCHOR}\\"" "${PF_CONF}" 2>/dev/null; then
            /bin/cp "${PF_CONF}" "/etc/pf.conf.ipkillswitch.bak" 2>/dev/null || true
            /bin/echo "" >> "${PF_CONF}"
            /bin/echo "anchor \\"${ANCHOR}\\"" >> "${PF_CONF}"
            /sbin/pfctl -f "${PF_CONF}" 2>/dev/null || true
          fi
        }

        case "${1:-}" in
          apply)
            ensure_anchor_loaded
            /sbin/pfctl -e 2>/dev/null || true
            /sbin/pfctl -a "${ANCHOR}" -f "${RULES_FILE}"
            ;;
          flush)
            /sbin/pfctl -a "${ANCHOR}" -F all 2>/dev/null || true
            ;;
          kill)
            PID="${2:-}"
            if [[ "${PID}" =~ ^[0-9]+$ ]]; then
              /bin/kill -9 "${PID}"
            else
              exit 1
            fi
            ;;
          *)
            echo "Usage: $0 {apply|flush|kill <pid>}" >&2
            exit 1
            ;;
        esac
        """

        let tempScript = "/tmp/ipkillswitch-helper-install.sh"
        do {
            try helperScript.write(toFile: tempScript, atomically: true, encoding: .utf8)
        } catch {
            return .failure(error)
        }

        let sudoersLine = "\(username) ALL=(root) NOPASSWD: \(helperScriptPath)"
        let installCmd = """
        /bin/mkdir -p '\(supportDir)'; \
        /bin/cp '\(tempScript)' '\(helperScriptPath)'; \
        /usr/sbin/chown root:wheel '\(helperScriptPath)'; \
        /bin/chmod 755 '\(helperScriptPath)'; \
        /bin/rm -f '\(tempScript)'; \
        /bin/echo '\(sudoersLine)' > '\(sudoersPath)'; \
        /usr/sbin/chown root:wheel '\(sudoersPath)'; \
        /bin/chmod 440 '\(sudoersPath)'; \
        /usr/sbin/visudo -cf '\(sudoersPath)'
        """

        let result = await ShellRunner.runPrivileged(installCmd)
        if result.exitCode == 0 {
            return .success("Passwordless Privileged Helper installed. Auto-Protect and Kill Switch now execute instantaneously.")
        } else {
            let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(NSError(
                domain: "IPKillSwitch.Helper",
                code: Int(result.exitCode),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Helper installation cancelled or failed." : msg]
            ))
        }
    }

    /// Removes the helper script and sudoers rule cleanly.
    static func uninstall() async -> Result<String, Error> {
        let cmd = """
        /bin/rm -f '\(sudoersPath)' '\(helperScriptPath)'; \
        /bin/rmdir '\(supportDir)' 2>/dev/null || true
        """
        let result = await ShellRunner.runPrivileged(cmd)
        if result.exitCode == 0 {
            return .success("Privileged Helper uninstalled.")
        } else {
            let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(NSError(
                domain: "IPKillSwitch.Helper",
                code: Int(result.exitCode),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Failed to uninstall helper." : msg]
            ))
        }
    }
}
