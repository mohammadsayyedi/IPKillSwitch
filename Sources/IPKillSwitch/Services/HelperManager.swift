import Foundation

enum HelperManager {
    static let helperPath = "/usr/local/libexec/ipkillswitch-helper"
    static let sudoersPath = "/etc/sudoers.d/ipkillswitch"
    static let anchorName = "com.ipkillswitch"
    static let rulesFilePath = "/tmp/ipkillswitch.pf.conf"

    static var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: helperPath) &&
        FileManager.default.fileExists(atPath: sudoersPath)
    }

    /// Checks whether the passwordless sudo helper actually works right now without prompting.
    static func verifyPasswordlessAccess() async -> Bool {
        guard FileManager.default.isExecutableFile(atPath: helperPath) else { return false }
        let res = await ShellRunner.run("/usr/bin/sudo", arguments: ["-n", helperPath, "status"], timeout: 3.0)
        return res.exitCode == 0
    }

    /// Installs a strictly-scoped root-owned helper script and sudoers.d rule via a one-time admin prompt.
    static func installHelper() async -> Result<String, Error> {
        let currentUser = NSUserName()
        let helperScript = """
        #!/bin/sh
        set -e
        ACTION="$1"
        case "$ACTION" in
          apply)
            /sbin/pfctl -e 2>/dev/null || true
            /sbin/pfctl -a \(anchorName) -f \(rulesFilePath)
            ;;
          flush)
            /sbin/pfctl -a \(anchorName) -F all 2>/dev/null || true
            ;;
          status)
            /sbin/pfctl -a \(anchorName) -sr >/dev/null 2>&1 || true
            exit 0
            ;;
          kill)
            PID="$2"
            case "$PID" in
              ''|*[!0-9]*) exit 1 ;;
            esac
            /bin/kill -9 "$PID"
            ;;
          *)
            echo "Unknown action" >&2
            exit 1
            ;;
        esac
        """

        let tempScript = "/tmp/ipkillswitch-helper.tmp"
        let tempSudoers = "/tmp/ipkillswitch-sudoers.tmp"
        let sudoersContent = "\(currentUser) ALL=(root) NOPASSWD: \(helperPath) *\n"

        do {
            try helperScript.write(toFile: tempScript, atomically: true, encoding: .utf8)
            try sudoersContent.write(toFile: tempSudoers, atomically: true, encoding: .utf8)
        } catch {
            return .failure(error)
        }

        let installCmd = """
        mkdir -p /usr/local/libexec && \
        cp \(tempScript) \(helperPath) && \
        chown root:wheel \(helperPath) && \
        chmod 755 \(helperPath) && \
        cp \(tempSudoers) \(sudoersPath) && \
        chown root:wheel \(sudoersPath) && \
        chmod 440 \(sudoersPath) && \
        /usr/sbin/visudo -cf \(sudoersPath) && \
        rm -f \(tempScript) \(tempSudoers)
        """

        let res = await ShellRunner.runPrivileged(installCmd)
        if res.exitCode == 0 {
            return .success("Passwordless helper installed. Kill Switch & Auto-Protect now execute instantly.")
        } else {
            let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(NSError(
                domain: "IPKillSwitch.Helper",
                code: Int(res.exitCode),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Helper installation cancelled or failed." : msg]
            ))
        }
    }

    /// Removes the helper script and sudoers entry cleanly.
    static func uninstallHelper() async -> Result<String, Error> {
        let cmd = "rm -f \(helperPath) \(sudoersPath)"
        let res = await ShellRunner.runPrivileged(cmd)
        if res.exitCode == 0 {
            return .success("Passwordless helper removed.")
        } else {
            let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(NSError(
                domain: "IPKillSwitch.Helper",
                code: Int(res.exitCode),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Failed to uninstall helper." : msg]
            ))
        }
    }

    static func runHelper(action: String, argument: String? = nil) async -> ShellResult? {
        guard isInstalled else { return nil }
        var args = ["-n", helperPath, action]
        if let arg = argument {
            args.append(arg)
        }
        let res = await ShellRunner.run("/usr/bin/sudo", arguments: args, timeout: 6.0)
        return res
    }
}
