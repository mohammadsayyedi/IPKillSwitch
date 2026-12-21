import Foundation

/// Client for the privileged helper (Resources/ipkillswitch-pf-helper.sh).
///
/// Fast path: `sudo -n <installed helper> ...` (no prompt, a few milliseconds).
/// Fallback:  the bundled copy of the helper through the macOS admin dialog.
///
/// The app never runs `pfctl`, never writes a ruleset or a hosts file anywhere,
/// and never copies files as root. Feature rules and domain lists go to the
/// helper on stdin; the helper validates them before touching pf or /etc/hosts.
final class FirewallController: @unchecked Sendable {
    static let shared = FirewallController()

    static let installedHelperPath = "/Library/PrivilegedHelperTools/com.ipkillswitch.pf-helper"
    /// Must match HELPER_VERSION in the helper script.
    static let expectedHelperVersion = 3

    struct Outcome: Equatable {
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

    /// Replaces a feature anchor. Empty rules remove it.
    func setAnchor(_ anchor: FeatureAnchor, rules: String) -> Outcome {
        runHelper(verb: "anchor-set", args: [anchor.rawValue], stdin: rules)
    }

    func clearAnchor(_ anchor: FeatureAnchor) -> Outcome {
        runHelper(verb: "anchor-clear", args: [anchor.rawValue])
    }

    /// Sinkholes exactly these domains in /etc/hosts (empty list removes the block).
    func setBlockedDomains(_ domains: [String]) -> Outcome {
        runHelper(verb: "hosts-set", args: [], stdin: domains.joined(separator: "\n") + "\n")
    }

    /// Flushes the DNS caches. Never prompts: without the helper only the
    /// unprivileged dscacheutil flush runs.
    func flushDNS() {
        _ = ProcessRunner.run("/usr/bin/dscacheutil", ["-flushcache"])
        if isHelperInstalled {
            _ = ProcessRunner.run("/usr/bin/sudo", ["-n", Self.installedHelperPath, "flush-dns"])
        }
    }

    func installHelper() -> Outcome {
        guard let bundled = bundledHelperPath else {
            return Outcome(success: false, message: "Helper script missing from app bundle.")
        }
        let res = runAsAdmin(helperPath: bundled, verb: "install", args: [NSUserName()], stdin: nil)
        return Outcome(success: res.exitCode == 0, message: res.exitCode == 0 ? res.stdout : Self.cleanError(res))
    }

    func uninstallHelper() -> Outcome {
        let path = isHelperInstalled ? Self.installedHelperPath : bundledHelperPath
        guard let path else { return Outcome(success: false, message: "Helper not found.") }
        let res = runAsAdmin(helperPath: path, verb: "uninstall", args: [], stdin: nil)
        return Outcome(success: res.exitCode == 0, message: res.exitCode == 0 ? res.stdout : Self.cleanError(res))
    }

    // MARK: - Private

    private func runHelper(verb: String, args: [String], stdin: String? = nil) -> Outcome {
        if isHelperInstalled {
            let res = ProcessRunner.run("/usr/bin/sudo", ["-n", Self.installedHelperPath, verb] + args, stdin: stdin)
            if res.exitCode == 0 {
                return Outcome(success: true, message: res.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            // A sudo refusal (no passwordless rule) falls back to the admin dialog;
            // anything the helper itself reports (validation, pf errors) is final.
            if !Self.isSudoRefusal(res) {
                return Outcome(success: false, message: Self.cleanError(res))
            }
        }
        // Fallback: admin dialog. Slower, but enforced by the same helper code.
        let path = isHelperInstalled ? Self.installedHelperPath : bundledHelperPath
        guard let path else {
            return Outcome(success: false, message: "Firewall helper is not available.")
        }
        let res = runAsAdmin(helperPath: path, verb: verb, args: args, stdin: stdin)
        if res.exitCode == 0 {
            return Outcome(success: true, message: res.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return Outcome(success: false, message: Self.cleanError(res))
    }

    static func isSudoRefusal(_ res: ProcessRunner.Result) -> Bool {
        res.exitCode == 1 && res.stderr.contains("sudo:")
    }

    static func cleanError(_ res: ProcessRunner.Result) -> String {
        let text = (res.stderr.isEmpty ? res.stdout : res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("User canceled") || text.contains("(-128)") {
            return "Administrator authorization was cancelled."
        }
        return text.isEmpty ? "Helper failed (exit \(res.exitCode))." : text
    }

    /// Runs `/bin/bash <helper> <verb> <args> [< input]` with administrator privileges.
    /// Each argument is single-quoted for the shell and then escaped for the
    /// AppleScript string literal, so nothing can break out of its argument.
    /// Input goes through a file in a fresh 0700 directory under the per-user
    /// temporary folder (not /tmp); the helper validates it like stdin.
    private func runAsAdmin(helperPath: String, verb: String, args: [String], stdin: String?) -> ProcessRunner.Result {
        var command = (["/bin/bash", helperPath, verb] + args).map(Self.shellQuote).joined(separator: " ")
        var inputDir: URL?
        if let stdin {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ipks-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                let file = dir.appendingPathComponent("input")
                try Data(stdin.utf8).write(to: file, options: .withoutOverwriting)
                command += " < " + Self.shellQuote(file.path)
                inputDir = dir
            } catch {
                return ProcessRunner.Result(exitCode: -1, stdout: "", stderr: "Could not prepare helper input: \(error.localizedDescription)")
            }
        }
        defer { if let inputDir { try? FileManager.default.removeItem(at: inputDir) } }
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

/// Runs a process with a fixed environment, optional stdin, and stdout/stderr read
/// concurrently (so a full pipe buffer can never deadlock the child).
enum ProcessRunner {
    struct Result: Equatable {
        var exitCode: Int32
        var stdout: String
        var stderr: String
    }

    /// A helper that exits before reading all of stdin (e.g. on a validation error)
    /// must not take the app down with SIGPIPE; the write then just fails.
    private static let ignoreSIGPIPE: Void = { signal(SIGPIPE, SIG_IGN) }()

    static func run(_ executable: String, _ arguments: [String], stdin: String? = nil) -> Result {
        _ = ignoreSIGPIPE
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
        let outPipe = Pipe()
        let errPipe = Pipe()
        let inPipe = stdin.map { _ in Pipe() }
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = inPipe ?? FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return Result(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }

        final class Box: @unchecked Sendable { var out = Data(); var err = Data() }
        let box = Box()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            box.out = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            box.err = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        if let inPipe, let stdin {
            let handle = inPipe.fileHandleForWriting
            try? handle.write(contentsOf: Data(stdin.utf8))
            try? handle.close()
        }
        group.wait()
        process.waitUntilExit()
        return Result(
            exitCode: process.terminationStatus,
            stdout: String(data: box.out, encoding: .utf8) ?? "",
            stderr: String(data: box.err, encoding: .utf8) ?? ""
        )
    }
}
