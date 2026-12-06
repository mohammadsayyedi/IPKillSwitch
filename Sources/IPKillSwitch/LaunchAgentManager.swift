import Foundation

final class LaunchAgentManager {
    private let label = "com.ipkillswitch.app"

    private var plistURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    func isEnabled() -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    func enable() -> (success: Bool, error: String?) {
        let execPath: String
        let appsPath = "/Applications/IPKillSwitch.app/Contents/MacOS/IPKillSwitch"
        if FileManager.default.isExecutableFile(atPath: appsPath) {
            execPath = appsPath
        } else if let bundleExec = Bundle.main.executablePath {
            execPath = bundleExec
        } else {
            return (false, "Could not determine application executable path.")
        }

        let dir = plistURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return (false, error.localizedDescription)
        }

        let plistDict: [String: Any] = [
            "Label": label,
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": [
                "SuccessfulExit": false
            ],
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua"
        ]

        do {
            let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
        } catch {
            return (false, error.localizedDescription)
        }

        // Register with launchctl for current GUI domain (best effort)
        let uid = getuid()
        _ = runLaunchctl(["bootout", "gui/\(uid)/\(label)"])
        _ = runLaunchctl(["bootstrap", "gui/\(uid)", plistURL.path])

        return (true, nil)
    }

    func disable() -> (success: Bool, error: String?) {
        let uid = getuid()
        _ = runLaunchctl(["bootout", "gui/\(uid)/\(label)"])

        if FileManager.default.fileExists(atPath: plistURL.path) {
            do {
                try FileManager.default.removeItem(at: plistURL)
            } catch {
                return (false, error.localizedDescription)
            }
        }
        return (true, nil)
    }

    private func runLaunchctl(_ args: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}
