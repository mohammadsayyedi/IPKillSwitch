import Foundation
import AppKit
import UserNotifications
import IPKillSwitchCore

struct KillSwitchExecutionResult {
    var actionsTaken: [String]
    var firewallBlocked: Bool
    var wifiTurnedOff: Bool
    var killedApps: [String]
    var errors: [String]
}

/// Executes the kill switch actions. Ordering matters:
/// 1. pf block first: it is the only action that actually stops packets, and with
///    the helper installed it completes in milliseconds.
/// 2. Wi-Fi off and app termination then run in parallel.
/// 3. Sound and notification last.
final class KillSwitchEngine: @unchecked Sendable {
    let firewall: FirewallController

    init(firewall: FirewallController) {
        self.firewall = firewall
    }

    func execute(settings: AppSettings, wifiDevice: String?, reason: String) -> KillSwitchExecutionResult {
        dispatchPrecondition(condition: .notOnQueue(.main))
        var actions: [String] = []
        var errors: [String] = []
        var firewallBlocked = false

        if settings.actionBlockFirewall {
            let plan = FirewallLockPlan.block(allowLAN: settings.allowLANInFirewall, persist: settings.persistLockAcrossReboot)
            let res = firewall.lock(plan)
            if res.success {
                firewallBlocked = true
                actions.append(settings.allowLANInFirewall ? "pf firewall: all internet blocked (LAN allowed)" : "pf firewall: all traffic blocked")
            } else {
                errors.append("Firewall block failed: \(res.message)")
            }
        }

        // Wi-Fi off and app termination run in parallel; results are collected in a box.
        final class Results: @unchecked Sendable {
            var wifiTurnedOff = false
            var wifiError: String?
            var killedApps: [String] = []
        }
        let results = Results()
        let group = DispatchGroup()

        if settings.actionTurnOffWiFi, let device = wifiDevice {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let res = ProcessRunner.run("/usr/sbin/networksetup", ["-setairportpower", device, "off"])
                if res.exitCode == 0 { results.wifiTurnedOff = true } else { results.wifiError = res.stderr }
                group.leave()
            }
        }

        if settings.actionKillApps && !settings.targetApps.isEmpty {
            let targets = settings.targetApps
            group.enter()
            DispatchQueue.main.async {
                results.killedApps = Self.forceQuit(targets: targets)
                group.leave()
            }
        }

        // execute() always runs off the main thread, so waiting here cannot deadlock.
        group.wait()

        let wifiTurnedOff = results.wifiTurnedOff
        let killedApps = results.killedApps
        if wifiTurnedOff, let device = wifiDevice { actions.append("Wi-Fi (\(device)) turned OFF") }
        if let wifiError = results.wifiError { errors.append("Wi-Fi off failed: \(wifiError)") }
        if !killedApps.isEmpty { actions.append("Killed apps: \(killedApps.joined(separator: ", "))") }

        if settings.actionSoundAndNotification {
            DispatchQueue.main.async {
                NSSound(named: NSSound.Name("Sosumi"))?.play()
                Self.sendNotification(title: "IP Kill Switch Triggered!", body: reason)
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

    func turnWiFiOn(device: String) -> (success: Bool, error: String) {
        let res = ProcessRunner.run("/usr/sbin/networksetup", ["-setairportpower", device, "on"])
        return (res.exitCode == 0, res.stderr)
    }

    private static func forceQuit(targets: [KillTargetApp]) -> [String] {
        let myBundleID = Bundle.main.bundleIdentifier
        let targetBundleIDs = Set(targets.map { $0.bundleIdentifier.lowercased() })
        let targetNames = Set(targets.map { $0.name.lowercased() })
        var killed: [String] = []
        for app in NSWorkspace.shared.runningApplications {
            if let bid = app.bundleIdentifier, bid == myBundleID { continue }
            let bidMatch = app.bundleIdentifier.map { targetBundleIDs.contains($0.lowercased()) } ?? false
            let nameMatch = app.localizedName.map { targetNames.contains($0.lowercased()) } ?? false
            if (bidMatch || nameMatch) && app.forceTerminate() {
                killed.append(app.localizedName ?? app.bundleIdentifier ?? "App")
            }
        }
        return killed
    }

    // MARK: - Notifications

    static func requestNotificationPermission() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func sendNotification(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .defaultCritical
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}
