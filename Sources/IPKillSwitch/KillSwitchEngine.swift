import Foundation
import AppKit
import UserNotifications

struct KillSwitchExecutionResult {
    var actionsTaken: [String]
    var firewallBlocked: Bool
    var wifiTurnedOff: Bool
    var killedApps: [String]
    var errors: [String]
}

final class KillSwitchEngine {
    private let rulesFilePath = "/tmp/ipkillswitch.pf.conf"
    private let sudoersFilePath = "/etc/sudoers.d/ipkillswitch"

    func isPasswordlessFirewallConfigured() -> Bool {
        let result = runCommand("/usr/bin/sudo", ["-n", "/sbin/pfctl", "-s", "info"])
        return result.exitCode == 0
    }

    func installPasswordlessFirewallRule() -> (success: Bool, message: String) {
        let user = NSUserName()
        let cmd = """
        echo '\(user) ALL=(root) NOPASSWD: /sbin/pfctl' > \(sudoersFilePath) && \
        chmod 440 \(sudoersFilePath) && \
        /usr/sbin/visudo -cf \(sudoersFilePath)
        """
        let res = runWithAdminPrivileges(cmd)
        if res.exitCode == 0 {
            return (true, "Passwordless firewall rule installed.")
        } else {
            return (false, res.stderr.isEmpty ? "Admin authorization cancelled." : res.stderr)
        }
    }

    func removePasswordlessFirewallRule() -> (success: Bool, message: String) {
        let cmd = "rm -f \(sudoersFilePath)"
        let res = runWithAdminPrivileges(cmd)
        return (res.exitCode == 0, res.stderr)
    }

    func executeKillSwitch(settings: AppSettings, wifiDevice: String, reason: String) -> KillSwitchExecutionResult {
        var actions: [String] = []
        var errors: [String] = []
        var firewallBlocked = false
        var wifiTurnedOff = false
        var killedApps: [String] = []

        // 1. Force-quit target apps first (instantaneous, no privileges needed)
        if settings.actionKillApps && !settings.targetApps.isEmpty {
            let myBundleID = Bundle.main.bundleIdentifier
            let targetBundleIDs = Set(settings.targetApps.map { $0.bundleIdentifier.lowercased() })
            let targetNames = Set(settings.targetApps.map { $0.name.lowercased() })

            for app in NSWorkspace.shared.runningApplications {
                if let bid = app.bundleIdentifier, bid == myBundleID { continue }
                let bidMatch = app.bundleIdentifier.map { targetBundleIDs.contains($0.lowercased()) } ?? false
                let nameMatch = app.localizedName.map { targetNames.contains($0.lowercased()) } ?? false
                if bidMatch || nameMatch {
                    let appName = app.localizedName ?? app.bundleIdentifier ?? "App"
                    if app.forceTerminate() {
                        killedApps.append(appName)
                    }
                }
            }
            if !killedApps.isEmpty {
                actions.append("Killed apps: \(killedApps.joined(separator: ", "))")
            }
        }

        // 2. Turn off Wi-Fi (instantaneous, no privileges needed)
        if settings.actionTurnOffWiFi {
            let res = runCommand("/usr/sbin/networksetup", ["-setairportpower", wifiDevice, "off"])
            if res.exitCode == 0 {
                wifiTurnedOff = true
                actions.append("Wi-Fi (\(wifiDevice)) turned OFF")
            } else {
                errors.append("Wi-Fi off failed: \(res.stderr)")
            }
        }

        // 3. Block all traffic via macOS pf firewall
        if settings.actionBlockFirewall {
            let pfRes = blockWithFirewall(allowLAN: settings.allowLANInFirewall)
            if pfRes.success {
                firewallBlocked = true
                actions.append(settings.allowLANInFirewall ? "pf Firewall BLOCKED (LAN allowed)" : "pf Firewall BLOCKED (All traffic)")
            } else {
                errors.append("Firewall block failed: \(pfRes.error)")
            }
        }

        // 4. Sound & Notification
        if settings.actionSoundAndNotification {
            DispatchQueue.main.async {
                NSSound(named: NSSound.Name("Sosumi"))?.play()
                self.sendNotification(
                    title: "IP Kill Switch Triggered!",
                    body: reason
                )
            }
            actions.append("Alert notification sent")
        }

        return KillSwitchExecutionResult(
            actionsTaken: actions,
            firewallBlocked: firewallBlocked,
            wifiTurnedOff: wifiTurnedOff,
            killedApps: killedApps,
            errors: errors
        )
    }

    func restoreNetwork(wifiDevice: String, restoreFirewall: Bool, restoreWiFi: Bool) -> (actions: [String], errors: [String]) {
        var actions: [String] = []
        var errors: [String] = []

        if restoreFirewall {
            let pfRes = unblockFirewall()
            if pfRes.success {
                actions.append("pf Firewall restored")
            } else {
                errors.append("Firewall restore failed: \(pfRes.error)")
            }
        }

        if restoreWiFi {
            let res = runCommand("/usr/sbin/networksetup", ["-setairportpower", wifiDevice, "on"])
            if res.exitCode == 0 {
                actions.append("Wi-Fi (\(wifiDevice)) turned ON")
            } else {
                errors.append("Wi-Fi on failed: \(res.stderr)")
            }
        }

        return (actions, errors)
    }

    // MARK: - pf Firewall

    private func blockWithFirewall(allowLAN: Bool) -> (success: Bool, error: String) {
        var rules = """
        # IPKillSwitch Emergency Block Rules
        set skip on lo0
        """
        if allowLAN {
            rules += """

            pass out quick to { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }
            pass in quick from { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }
            """
        }
        rules += """

        block drop out all
        block drop in all
        """

        do {
            try rules.write(toFile: rulesFilePath, atomically: true, encoding: .utf8)
        } catch {
            return (false, "Could not write pf rules: \(error.localizedDescription)")
        }

        // Try passwordless sudo first for instant execution
        let sudoRes = runCommand("/usr/bin/sudo", ["-n", "/sbin/pfctl", "-f", rulesFilePath])
        if sudoRes.exitCode == 0 {
            _ = runCommand("/usr/bin/sudo", ["-n", "/sbin/pfctl", "-e"])
            return (true, "")
        }

        // Fallback to AppleScript admin dialog
        let adminRes = runWithAdminPrivileges("/sbin/pfctl -f \(rulesFilePath); /sbin/pfctl -e || true")
        if adminRes.exitCode == 0 {
            return (true, "")
        }
        return (false, adminRes.stderr)
    }

    private func unblockFirewall() -> (success: Bool, error: String) {
        let sudoRes = runCommand("/usr/bin/sudo", ["-n", "/sbin/pfctl", "-f", "/etc/pf.conf"])
        if sudoRes.exitCode == 0 {
            return (true, "")
        }

        let adminRes = runWithAdminPrivileges("/sbin/pfctl -f /etc/pf.conf")
        if adminRes.exitCode == 0 {
            return (true, "")
        }
        return (false, adminRes.stderr)
    }

    // MARK: - Notifications

    func requestNotificationPermission() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func sendNotification(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .defaultCritical
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    // MARK: - Process Helpers

    private func runCommand(_ executable: String, _ arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            process.waitUntilExit()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            return (
                process.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }

    private func runWithAdminPrivileges(_ shellCommand: String) -> (exitCode: Int32, stdout: String, stderr: String) {
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        return runCommand("/usr/bin/osascript", ["-e", script])
    }
}
