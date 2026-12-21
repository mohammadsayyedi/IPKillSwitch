import Foundation
import IPKillSwitchCore

/// Client for the privileged pf helper (Resources/ipkillswitch-pf-helper.sh).
///
/// Fast path: `sudo -n <installed helper> ...` (no prompt, a few milliseconds).
/// Fallback:  the bundled copy of the helper through the macOS admin dialog.
/// The app never runs `pfctl` itself and never writes a ruleset anywhere.
final class FirewallController: @unchecked Sendable {
    static let installedHelperPath = "/Library/PrivilegedHelperTools/com.ipkillswitch.pf-helper"
    /// Must match HELPER_VERSION in the helper script.
    static let expectedHelperVersion = 2

    struct Outcome {
        var success: Bool
        var message: String
    }

    var bundledHelperPath: String? {
        Bundle.main.path(forResource: "ipkillswitch-pf-helper", ofType: "sh")
    }

    var isHelperInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: Self.installedHelperPath)
    }

    /// Status from the installed helper without a password, or nil if that is not possible.
    func status() -> HelperStatus? {
        guard isHelperInstalled else { return nil }
        let res = ProcessRunner.run("/usr/bin/sudo", ["-n", Self.installedHelperPath, "status"])
        guard res.exitCode == 0 else { return nil }
        return HelperStatus.parse(res.stdout)
    }

    /// True when the installed helper runs without a prompt and is the expected version.
    func isReady() -> Bool {
        guard let s = status() else { return false }
        return s.helperVersion == Self.expectedHelperVersion
    }

    func lock(_ plan: FirewallLockPlan) -> Outcome {
        let args: [String]
        do {
            args = try plan.helperArguments()
        } catch {
            return Outcome(success: false, message: error.localizedDescription)
        }
        return runHelper(verb: "lock", args: args)
    }

    func unlock() -> Outcome {
        runHelper(verb: "unlock", args: [])
    }

    func installHelper() -> Outcome {
        guard let bundled = bundledHelperPath else {
            return Outcome(success: false, message: "Helper script missing from app bundle.")
        }
        let res = runAsAdmin(helperPath: bundled, verb: "install", args: [NSUserName()])
        return Outcome(success: res.exitCode == 0, message: res.exitCode == 0 ? res.stdout : Self.cleanError(res))
    }

    func uninstallHelper() -> Outcome {
        let path = isHelperInstalled ? Self.installedHelperPath : bundledHelperPath
        guard let path else { return Outcome(success: false, message: "Helper not found.") }
        let res = runAsAdmin(helperPath: path, verb: "uninstall", args: [])
        return Outcome(success: res.exitCode == 0, message: res.exitCode == 0 ? res.stdout : Self.cleanError(res))
    }

    // MARK: - Private

    private func runHelper(verb: String, args: [String]) -> Outcome {
        if isHelperInstalled {
            let res = ProcessRunner.run("/usr/bin/sudo", ["-n", Self.installedHelperPath, verb] + args)
            if res.exitCode == 0 {
                return Outcome(success: true, message: res.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            // Exit 1 from sudo itself means no passwordless rule; anything the helper
            // reports (validation, pf errors) is final and must not be retried.
            if !Self.isSudoRefusal(res) {
                return Outcome(success: false, message: Self.cleanError(res))
            }
        }
        // Fallback: admin dialog. Slower, but still enforced by the same helper code.
        let path = isHelperInstalled ? Self.installedHelperPath : bundledHelperPath
        guard let path else {
            return Outcome(success: false, message: "Firewall helper is not available.")
        }
        let res = runAsAdmin(helperPath: path, verb: verb, args: args)
        if res.exitCode == 0 {
            return Outcome(success: true, message: res.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return Outcome(success: false, message: Self.cleanError(res))
    }

    private static func isSudoRefusal(_ res: ProcessRunner.Result) -> Bool {
        res.exitCode == 1 && (res.stderr.contains("password is required") || res.stderr.contains("not allowed") || res.stderr.contains("sudo:"))
    }

    private static func cleanError(_ res: ProcessRunner.Result) -> String {
        let text = (res.stderr.isEmpty ? res.stdout : res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("User canceled") || text.contains("(-128)") {
            return "Administrator authorization was cancelled."
        }
        return text.isEmpty ? "Helper failed (exit \(res.exitCode))." : text
    }

    /// Runs `/bin/bash <helper> <verb> <args>` with administrator privileges.
    /// Each argument is single-quoted for the shell and then escaped for the
    /// AppleScript string literal, so paths with spaces or non-ASCII characters work
    /// and nothing can break out of its argument.
    private func runAsAdmin(helperPath: String, verb: String, args: [String]) -> ProcessRunner.Result {
        let command = (["/bin/bash", helperPath, verb] + args).map(Self.shellQuote).joined(separator: " ")
        let script = "do shell script \"\(Self.appleScriptEscape(command))\" with administrator privileges"
        return ProcessRunner.run("/usr/bin/osascript", ["-e", script])
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
