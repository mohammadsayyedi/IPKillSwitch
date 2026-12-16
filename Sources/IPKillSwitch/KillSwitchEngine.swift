import Foundation
import AppKit
import UserNotifications

struct KillSwitchExecutionResult {
    var actionsTaken: [String]
    var firewallBlocked: Bool
    var wifiTurnedOff: Bool
    var killedApps: [String]
    var killedAppURLs: [URL]
    var errors: [String]
}

final class KillSwitchEngine {
    private let rulesFilePath = "/tmp/ipkillswitch.pf.conf"
    private let vpnOnlyRulesFilePath = "/tmp/ipkillswitch.vpnonly.pf.conf"
    private let sudoersFilePath = "/etc/sudoers.d/ipkillswitch"

    func isPasswordlessFirewallConfigured() -> Bool {
        let result = runCommand("/usr/bin/sudo", ["-n", "/sbin/pfctl", "-s", "info"])
        return result.exitCode == 0
    }

    func installPasswordlessFirewallRule() -> (success: Bool, message: String) {
        let user = NSUserName()
        let tmpSudoers = "/tmp/ipkillswitch.sudoers.tmp"
        let cmd = """
        echo '\(user) ALL=(root) NOPASSWD: /sbin/pfctl, /usr/bin/killall -HUP mDNSResponder, /bin/cp /tmp/ipkillswitch.hosts.tmp /etc/hosts' > \(tmpSudoers) && \
        chmod 440 \(tmpSudoers) && \
        /usr/sbin/visudo -cf \(tmpSudoers) && \
        mv \(tmpSudoers) \(sudoersFilePath)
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
        var killedAppURLs: [URL] = []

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
                    let bundleURL = app.bundleURL
                    if app.forceTerminate() {
                        killedApps.append(appName)
                        if let bundleURL, !killedAppURLs.contains(bundleURL) {
                            killedAppURLs.append(bundleURL)
                        }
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
            let pfRes = blockWithFirewall(
                allowLAN: settings.allowLANInFirewall,
                blockIPv6: settings.blockIPv6InFirewall,
                flushStates: settings.flushStatesAndDNS
            )
            if pfRes.success {
                firewallBlocked = true
                var desc = settings.allowLANInFirewall ? "pf Firewall BLOCKED (LAN allowed)" : "pf Firewall BLOCKED (All traffic)"
                if settings.blockIPv6InFirewall { desc += " + IPv6 Blocked" }
                actions.append(desc)
            } else {
                errors.append("Firewall block failed: \(pfRes.error)")
            }
        }

        // 3b. Flush DNS cache asynchronously so it never delays Kill Switch completion
        if settings.flushStatesAndDNS {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.flushDNSCache()
            }
            actions.append("Flushed active states & DNS cache")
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
            killedAppURLs: killedAppURLs,
            errors: errors
        )
    }

    func relaunchApps(_ urls: [URL]) -> [String] {
        var relaunched: [String] = []
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        for url in urls {
            NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
            relaunched.append(url.deletingPathExtension().lastPathComponent)
        }
        return relaunched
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

    // MARK: - Strict VPN-Only Zero-Leak Mode

    func enableStrictVPNOnlyFirewall(vpnInterfaces: [String], settings: AppSettings) -> (success: Bool, message: String) {
        guard !vpnInterfaces.isEmpty else {
            return (false, "No active VPN interface (utun/ppp/wg) detected for Strict VPN-Only mode.")
        }

        let endpointIPs = detectVPNEndpointHostRoutes()
        var rules = """
        # IPKillSwitch Strict VPN-Only Zero-Leak Rules
        set skip on lo0
        """

        if settings.blockIPv6InFirewall {
            rules += "\nblock drop quick inet6 all"
        }

        // Allow DHCP so Wi-Fi can renew IP
        rules += "\npass quick proto udp from any port 67:68 to any port 67:68"

        if settings.allowLANInFirewall {
            rules += """

            pass out quick inet to { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }
            pass in quick inet from { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }
            """
        }

        // Allow encrypted outer packets to detected VPN server endpoints
        for ip in endpointIPs {
            rules += "\npass out quick inet to \(ip)"
            rules += "\npass in quick inet from \(ip)"
        }

        // Allow traffic inside active VPN tunnel interface(s)
        for iface in vpnInterfaces {
            rules += "\npass quick on \(iface) inet all"
            if !settings.blockIPv6InFirewall {
                rules += "\npass quick on \(iface) inet6 all"
            }
        }

        rules += """

        block drop out all
        block drop in all
        """

        do {
            try rules.write(toFile: vpnOnlyRulesFilePath, atomically: true, encoding: .utf8)
        } catch {
            return (false, "Could not write VPN-only pf rules: \(error.localizedDescription)")
        }

        let res = applyPFRules(at: vpnOnlyRulesFilePath, flushStates: settings.flushStatesAndDNS)
        if res.success {
            if settings.flushStatesAndDNS { flushDNSCache() }
            return (true, "Strict VPN-Only active on \(vpnInterfaces.joined(separator: ", "))")
        }
        return (false, res.error)
    }

    private func detectVPNEndpointHostRoutes() -> [String] {
        // Finds /32 public host routes on physical en* interfaces (how macOS VPN clients route outer tunnel traffic)
        let output = runCommand("/usr/sbin/netstat", ["-rn", "-f", "inet"]).stdout
        var endpoints: [String] = []
        for line in output.components(separatedBy: .newlines) {
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 4 else { continue }
            let dest = parts[0]
            let flags = parts[2]
            let netif = parts[3]
            if netif.hasPrefix("en") && flags.contains("H") && flags.contains("G") {
                let cleanIP = dest.components(separatedBy: "/").first ?? dest
                if isPublicIPv4(cleanIP) && !endpoints.contains(cleanIP) {
                    endpoints.append(cleanIP)
                }
            }
        }
        return endpoints
    }

    private func isPublicIPv4(_ ip: String) -> Bool {
        let octets = ip.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ $0 >= 0 && $0 <= 255 }) else { return false }
        if octets[0] == 10 || octets[0] == 127 || octets[0] == 0 { return false }
        if octets[0] == 192 && octets[1] == 168 { return false }
        if octets[0] == 169 && octets[1] == 254 { return false }
        if octets[0] == 172 && (16...31).contains(octets[1]) { return false }
        if octets[0] >= 224 { return false }
        return true
    }

    // MARK: - pf Firewall

    static func generateBlockRules(allowLAN: Bool, blockIPv6: Bool) -> String {
        var rules = """
        # IPKillSwitch Emergency Block Rules
        set skip on lo0
        """
        if blockIPv6 {
            rules += "\nblock drop quick inet6 all"
        }
        if allowLAN {
            rules += """

            pass out quick inet to { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }
            pass in quick inet from { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }
            """
        }
        rules += """

        block drop out all
        block drop in all
        """
        return rules + "\n"
    }

    private func blockWithFirewall(allowLAN: Bool, blockIPv6: Bool, flushStates: Bool) -> (success: Bool, error: String) {
        let rules = Self.generateBlockRules(allowLAN: allowLAN, blockIPv6: blockIPv6)

        do {
            try rules.write(toFile: rulesFilePath, atomically: true, encoding: .utf8)
        } catch {
            return (false, "Could not write pf rules: \(error.localizedDescription)")
        }

        return applyPFRules(at: rulesFilePath, flushStates: flushStates)
    }

    private func applyPFRules(at path: String, flushStates: Bool) -> (success: Bool, error: String) {
        // Try passwordless sudo first for instant execution
        let sudoRes = runCommand("/usr/bin/sudo", ["-n", "/sbin/pfctl", "-f", path])
        if sudoRes.exitCode == 0 {
            _ = runCommand("/usr/bin/sudo", ["-n", "/sbin/pfctl", "-e"])
            if flushStates {
                _ = runCommand("/usr/bin/sudo", ["-n", "/sbin/pfctl", "-F", "states"])
            }
            return (true, "")
        }

        // Fallback to AppleScript admin dialog
        let flushCmd = flushStates ? "; /sbin/pfctl -F states || true" : ""
        let adminRes = runWithAdminPrivileges("/sbin/pfctl -f \(path); /sbin/pfctl -e || true\(flushCmd)")
        if adminRes.exitCode == 0 {
            return (true, "")
        }
        return (false, adminRes.stderr)
    }

    func flushDNSCache() {
        _ = runCommand("/usr/bin/dscacheutil", ["-flushcache"])
        _ = runCommand("/usr/bin/sudo", ["-n", "/usr/bin/killall", "-HUP", "mDNSResponder"])
    }

    func unblockFirewall() -> (success: Bool, error: String) {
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
