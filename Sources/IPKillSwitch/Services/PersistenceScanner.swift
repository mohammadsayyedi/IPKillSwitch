import Foundation

enum PersistenceScanner {
    /// Scans macOS LaunchAgents, LaunchDaemons, and user Crontab for persistent background items.
    static func scanAll() async -> [PersistenceItem] {
        var items: [PersistenceItem] = []

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dirs: [(String, PersistenceScope)] = [
            ("\(home)/Library/LaunchAgents", .userLaunchAgent),
            ("/Library/LaunchAgents", .globalLaunchAgent),
            ("/Library/LaunchDaemons", .systemLaunchDaemon)
        ]

        for (dirPath, scope) in dirs {
            items.append(contentsOf: scanPlistDirectory(dirPath, scope: scope))
        }

        // Also inspect user crontab
        let cronItems = await scanUserCrontab()
        items.append(contentsOf: cronItems)

        // Sort suspicious first, then by scope and label
        return items.sorted {
            if $0.isSuspicious != $1.isSuspicious {
                return $0.isSuspicious && !$1.isSuspicious
            }
            return $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending
        }
    }

    private static func scanPlistDirectory(_ dirPath: String, scope: PersistenceScope) -> [PersistenceItem] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dirPath) else { return [] }
        var results: [PersistenceItem] = []

        for file in files where file.hasSuffix(".plist") {
            let fullPath = (dirPath as NSString).appendingPathComponent(file)
            guard let data = fm.contents(atPath: fullPath),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                continue
            }

            let label = (plist["Label"] as? String) ?? file.replacingOccurrences(of: ".plist", with: "")
            let program = plist["Program"] as? String
            let args = plist["ProgramArguments"] as? [String] ?? []
            let execPath = program ?? args.first ?? ""
            let runAtLoad = (plist["RunAtLoad"] as? Bool) ?? false
            let keepAlive: Bool
            if let kaBool = plist["KeepAlive"] as? Bool {
                keepAlive = kaBool
            } else if let kaDict = plist["KeepAlive"] as? [String: Any], !kaDict.isEmpty {
                keepAlive = true
            } else {
                keepAlive = false
            }
            let disabled = (plist["Disabled"] as? Bool) ?? false

            let (suspicious, reason) = evaluateSuspicion(label: label, execPath: execPath, args: args, keepAlive: keepAlive)

            results.append(PersistenceItem(
                id: fullPath,
                label: label,
                scope: scope,
                plistPath: fullPath,
                executablePath: execPath,
                arguments: args,
                runAtLoad: runAtLoad,
                keepAlive: keepAlive,
                isDisabled: disabled,
                isSuspicious: suspicious,
                suspicionReason: reason
            ))
        }
        return results
    }

    private static func scanUserCrontab() async -> [PersistenceItem] {
        let res = await ShellRunner.run("/usr/bin/crontab", arguments: ["-l"], timeout: 3.0)
        guard res.exitCode == 0 else { return [] }

        var items: [PersistenceItem] = []
        for (idx, rawLine) in res.stdout.split(separator: "\n").enumerated() {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let lower = line.lowercased()
            let suspicious = lower.contains("curl ") || lower.contains("wget ") || lower.contains("/tmp/") || lower.contains("base64") || lower.contains("python") || lower.contains("nc ")
            let reason = suspicious ? "Cron job invokes shell/network/temp script." : nil

            items.append(PersistenceItem(
                id: "crontab-\(idx)",
                label: "Crontab Entry #\(idx + 1)",
                scope: .cronJob,
                plistPath: "crontab -l",
                executablePath: line,
                arguments: [],
                runAtLoad: true,
                keepAlive: false,
                isDisabled: false,
                isSuspicious: suspicious,
                suspicionReason: reason
            ))
        }
        return items
    }

    private static func evaluateSuspicion(label: String, execPath: String, args: [String], keepAlive: Bool) -> (Bool, String?) {
        let joinedArgs = args.joined(separator: " ").lowercased()
        let lowerExec = execPath.lowercased()

        if ThreatAnalyzer.suspiciousPathPrefixes.contains(where: { execPath.hasPrefix($0) }) {
            return (true, "Launches executable from temporary or shared directory.")
        }
        if execPath.contains("/.") && !execPath.contains("/.Trash") {
            return (true, "Launches executable from a hidden dot-folder.")
        }
        if lowerExec.contains("/downloads/") {
            return (true, "Launches executable directly from Downloads folder.")
        }
        if (lowerExec.hasSuffix("/sh") || lowerExec.hasSuffix("/bash") || lowerExec.hasSuffix("/zsh") || lowerExec.hasSuffix("/python3") || lowerExec.hasSuffix("/osascript")) &&
            (joinedArgs.contains("curl ") || joinedArgs.contains("base64") || joinedArgs.contains("http://") || joinedArgs.contains("https://")) {
            return (true, "Persistent script downloads or decodes remote payload.")
        }
        if !execPath.isEmpty && execPath.hasPrefix("/") && !FileManager.default.fileExists(atPath: execPath) {
            return (true, "Orphaned persistence entry: target binary does not exist on disk.")
        }
        if keepAlive && label.lowercased().hasPrefix("com.apple.") && !execPath.hasPrefix("/System/") && !execPath.hasPrefix("/usr/") {
            return (true, "Impersonates 'com.apple.*' label for a non-system binary.")
        }
        return (false, nil)
    }

    /// Unloads a LaunchAgent/Daemon via launchctl.
    static func unloadItem(_ item: PersistenceItem) async -> Result<String, Error> {
        guard item.scope != .cronJob else {
            return .failure(NSError(domain: "IPKillSwitch.Persistence", code: 1, userInfo: [NSLocalizedDescriptionKey: "Edit crontab manually using 'crontab -e'."]))
        }

        if item.scope == .userLaunchAgent {
            let res = await ShellRunner.run("/bin/launchctl", arguments: ["unload", "-w", item.plistPath], timeout: 5.0)
            if res.exitCode == 0 {
                return .success("Unloaded & disabled \(item.label).")
            }
        }

        let priv = await ShellRunner.runPrivileged("/bin/launchctl unload -w \"\(item.plistPath)\"")
        if priv.exitCode == 0 {
            return .success("Unloaded & disabled \(item.label).")
        } else {
            return .failure(NSError(
                domain: "IPKillSwitch.Persistence",
                code: Int(priv.exitCode),
                userInfo: [NSLocalizedDescriptionKey: priv.stderr.isEmpty ? "Failed to unload \(item.label)." : priv.stderr]
            ))
        }
    }
}
