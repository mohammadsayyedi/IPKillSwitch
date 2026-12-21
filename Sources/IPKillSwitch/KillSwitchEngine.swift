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

/// Executes kill-switch actions. Every firewall operation goes through the
/// privileged helper (see FirewallController and docs/TECHNICAL.md): the app no
/// longer writes pf rules to /tmp or runs pfctl itself.
final class KillSwitchEngine {
    private let firewall: FirewallController

    init(firewall: FirewallController = .shared) {
        self.firewall = firewall
    }

    /// True when the installed helper (current version) runs without a password.
    func isPasswordlessFirewallConfigured() -> Bool {
        firewall.isReady()
    }

    /// Installs the root-owned helper, its single-file sudoers rule and the boot
    /// guard. Replaces the old rule that allowed `/sbin/pfctl` with any argument.
    func installPasswordlessFirewallRule() -> (success: Bool, message: String) {
        let res = firewall.installHelper()
        return (res.success, res.success ? "Firewall helper installed." : res.message)
    }

    func removePasswordlessFirewallRule() -> (success: Bool, message: String) {
        let res = firewall.uninstallHelper()
        return (res.success, res.message)
    }

    func firewallStatus() -> HelperStatus? {
        firewall.status()
    }

    func executeKillSwitch(settings: AppSettings, wifiDevice: String, reason: String) -> KillSwitchExecutionResult {
        var actions: [String] = []
        var errors: [String] = []
        var firewallBlocked = false
        var wifiTurnedOff = false
        var killedApps: [String] = []
        var killedAppURLs: [URL] = []

        func blockFirewall() {
            let plan = FirewallLockPlan.block(
                allowLAN: settings.allowLANInFirewall,
                blockIPv6: settings.blockIPv6InFirewall,
                persist: settings.persistLockAcrossReboot
            )
            let res = firewall.lock(plan)
            if res.success {
                firewallBlocked = true
                var desc = settings.allowLANInFirewall ? "pf Firewall BLOCKED (LAN allowed, DNS blocked)" : "pf Firewall BLOCKED (All traffic)"
                if settings.blockIPv6InFirewall { desc += " + IPv6 Blocked" }
                desc += " + open connections cut"
                actions.append(desc)
            } else {
                errors.append("Firewall block failed: \(res.message)")
            }
        }

        func killApps() {
            guard settings.actionKillApps && !settings.targetApps.isEmpty else { return }
            let result = Thread.isMainThread
                ? Self.forceQuit(settings.targetApps)
                : DispatchQueue.main.sync { Self.forceQuit(settings.targetApps) }
            killedApps = result.names
            killedAppURLs = result.urls
            if !killedApps.isEmpty {
                actions.append("Killed apps: \(killedApps.joined(separator: ", "))")
            }
        }

        func wifiOff() {
            guard settings.actionTurnOffWiFi else { return }
            let res = ProcessRunner.run("/usr/sbin/networksetup", ["-setairportpower", wifiDevice, "off"])
            if res.exitCode == 0 {
                wifiTurnedOff = true
                actions.append("Wi-Fi (\(wifiDevice)) turned OFF")
            } else {
                errors.append("Wi-Fi off failed: \(res.stderr)")
            }
        }

        // With the helper installed the pf block takes a few milliseconds and is the
        // only action that stops every packet, so it goes first. Without it the
        // admin dialog would hold everything up, so the unprivileged actions go first.
        let helperReady = settings.actionBlockFirewall && firewall.isReady()
        if helperReady {
            blockFirewall()
            wifiOff()
            killApps()
        } else {
            killApps()
            wifiOff()
            if settings.actionBlockFirewall { blockFirewall() }
        }

        if settings.flushStatesAndDNS {
            // pf states are always flushed by the helper on lock; the DNS cache
            // flush runs in the background so it never delays the kill switch.
            DispatchQueue.global(qos: .utility).async { [firewall] in firewall.flushDNS() }
            actions.append("Flushed active states & DNS cache")
        }

        if settings.actionSoundAndNotification {
            DispatchQueue.main.async {
                NSSound(named: NSSound.Name("Sosumi"))?.play()
                self.sendNotification(title: "IP Kill Switch Triggered!", body: reason)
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

    private static func forceQuit(_ targets: [KillTargetApp]) -> (names: [String], urls: [URL]) {
        let myBundleID = Bundle.main.bundleIdentifier
        let targetBundleIDs = Set(targets.map { $0.bundleIdentifier.lowercased() })
        let targetNames = Set(targets.map { $0.name.lowercased() })
        var names: [String] = []
        var urls: [URL] = []
        for app in NSWorkspace.shared.runningApplications {
            if let bid = app.bundleIdentifier, bid == myBundleID { continue }
            let bidMatch = app.bundleIdentifier.map { targetBundleIDs.contains($0.lowercased()) } ?? false
            let nameMatch = app.localizedName.map { targetNames.contains($0.lowercased()) } ?? false
            if bidMatch || nameMatch {
                let appName = app.localizedName ?? app.bundleIdentifier ?? "App"
                let bundleURL = app.bundleURL
                if app.forceTerminate() {
                    names.append(appName)
                    if let bundleURL, !urls.contains(bundleURL) { urls.append(bundleURL) }
                }
            }
        }
        return (names, urls)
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

    /// `firewallRestored` is false when the firewall was asked to restore and
    /// failed: the caller must then keep treating the network as locked.
    func restoreNetwork(wifiDevice: String, restoreFirewall: Bool, restoreWiFi: Bool) -> (actions: [String], errors: [String], firewallRestored: Bool) {
        var actions: [String] = []
        var errors: [String] = []
        var firewallRestored = true

        if restoreFirewall {
            let pfRes = unblockFirewall()
            if pfRes.success {
                actions.append("pf Firewall restored")
            } else {
                firewallRestored = false
                errors.append("Firewall restore failed: \(pfRes.error)")
            }
        }

        if restoreWiFi {
            let res = ProcessRunner.run("/usr/sbin/networksetup", ["-setairportpower", wifiDevice, "on"])
            if res.exitCode == 0 {
                actions.append("Wi-Fi (\(wifiDevice)) turned ON")
            } else {
                errors.append("Wi-Fi on failed: \(res.stderr)")
            }
        }

        return (actions, errors, firewallRestored)
    }

    // MARK: - Strict VPN-Only Zero-Leak Mode

    /// Builds the Strict VPN-Only lock: only the VPN tunnel(s) and the VPN
    /// server(s) are reachable, DNS outside the tunnel is dropped.
    static func strictVPNOnlyPlan(vpnInterfaces: [String], endpoints: [String], settings: AppSettings) -> FirewallLockPlan {
        FirewallLockPlan(
            mode: .vpn,
            allowLAN: settings.allowLANInFirewall,
            blockIPv6: settings.blockIPv6InFirewall,
            persist: settings.persistLockAcrossReboot,
            tunnels: vpnInterfaces.filter(IPAddressTools.isTunnelInterface),
            endpoints: endpoints.filter(IPAddressTools.isUsableEndpoint)
        )
    }

    func enableStrictVPNOnlyFirewall(vpnInterfaces: [String], endpoints: [String], settings: AppSettings) -> (success: Bool, message: String, plan: FirewallLockPlan?) {
        let tunnels = vpnInterfaces.filter(IPAddressTools.isTunnelInterface)
        guard !tunnels.isEmpty else {
            return (false, "No active VPN interface (utun/ppp/wg) detected for Strict VPN-Only mode.", nil)
        }
        let usable = endpoints.filter(IPAddressTools.isUsableEndpoint)
        guard !usable.isEmpty else {
            // Without the server address the lock would also cut the VPN itself.
            return (false, "Could not find the VPN server address, so Strict VPN-Only was not enabled (it would also block the VPN). Add the server IP under Settings → Strict VPN-Only.", nil)
        }
        let plan = Self.strictVPNOnlyPlan(vpnInterfaces: tunnels, endpoints: usable, settings: settings)
        let res = firewall.lock(plan)
        if res.success {
            if settings.flushStatesAndDNS {
                DispatchQueue.global(qos: .utility).async { [firewall] in firewall.flushDNS() }
            }
            return (true, "Strict VPN-Only active on \(plan.tunnels.joined(separator: ", ")) → \(plan.endpoints.joined(separator: ", "))", plan)
        }
        return (false, res.message, nil)
    }

    /// /32 public host routes on physical interfaces: how many VPN clients route
    /// their outer tunnel traffic. Used next to the SystemConfiguration
    /// ServerAddress to find the VPN server for Strict VPN-Only.
    static func detectVPNEndpointHostRoutes() -> [String] {
        let output = ProcessRunner.run("/usr/sbin/netstat", ["-rn", "-f", "inet"]).stdout
        return parseVPNEndpointHostRoutes(output)
    }

    static func parseVPNEndpointHostRoutes(_ output: String) -> [String] {
        var endpoints: [String] = []
        for line in output.components(separatedBy: .newlines) {
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 4 else { continue }
            let dest = parts[0]
            let flags = parts[2]
            let netif = parts[3]
            if netif.hasPrefix("en") && flags.contains("H") && flags.contains("G") {
                let cleanIP = dest.components(separatedBy: "/").first ?? dest
                if IPAddressTools.family(of: cleanIP) == .v4, IPAddressTools.isUsableEndpoint(cleanIP),
                   !IPAddressTools.isPrivateOrLocal(cleanIP), !endpoints.contains(cleanIP) {
                    endpoints.append(cleanIP)
                }
            }
        }
        return endpoints
    }

    // MARK: - pf Firewall

    func flushDNSCache() {
        firewall.flushDNS()
    }

    func unblockFirewall() -> (success: Bool, error: String) {
        let res = firewall.unlock()
        return (res.success, res.message)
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
}
