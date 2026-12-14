import Foundation
import UserNotifications

/// Native macOS notification manager with interactive quick actions
/// (Block IP, Kill Process, Activate Kill Switch).
/// Safely no-ops when launched as a bare CLI executable without an `.app` bundle.
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    private let threatCategoryID = "THREAT_ALERT"
    private let vpnCategoryID = "VPN_ALERT"
    private let actionBlockIP = "ACTION_BLOCK_IP"
    private let actionKillProcess = "ACTION_KILL_PROCESS"
    private let actionActivateKillSwitch = "ACTION_ACTIVATE_KILLSWITCH"

    var onBlockIP: ((String) -> Void)?
    var onKillProcess: ((Int32, String) -> Void)?
    var onActivateKillSwitch: (() -> Void)?

    private var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func configure() {
        guard isBundledApp else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let blockAction = UNNotificationAction(identifier: actionBlockIP, title: "Block Remote IP", options: [.destructive])
        let killAction = UNNotificationAction(identifier: actionKillProcess, title: "Kill Process", options: [.destructive])
        let threatCategory = UNNotificationCategory(
            identifier: threatCategoryID,
            actions: [blockAction, killAction],
            intentIdentifiers: [],
            options: []
        )

        let ksAction = UNNotificationAction(identifier: actionActivateKillSwitch, title: "Activate Kill Switch", options: [.destructive])
        let vpnCategory = UNNotificationCategory(
            identifier: vpnCategoryID,
            actions: [ksAction],
            intentIdentifiers: [],
            options: []
        )

        center.setNotificationCategories([threatCategory, vpnCategory])
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func sendThreatNotification(connection: NetworkConnection) {
        guard isBundledApp else { return }
        let content = UNMutableNotificationContent()
        content.title = "[\(connection.threatLevel.rawValue.uppercased())] Outbound Threat: \(connection.processName)"
        let reason = connection.threatReasons.first?.title ?? "Suspicious outbound traffic"
        content.body = "\(connection.processName) (PID \(connection.pid)) → \(connection.remoteIP):\(connection.remotePort) • \(reason)"
        content.sound = .defaultCritical
        content.categoryIdentifier = threatCategoryID
        content.userInfo = [
            "remoteIP": connection.remoteIP,
            "pid": Int(connection.pid),
            "processName": connection.processName
        ]

        let request = UNNotificationRequest(identifier: "threat-\(connection.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func sendVPNAlert(title: String, body: String) {
        guard isBundledApp else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = vpnCategoryID

        let request = UNNotificationRequest(identifier: "vpn-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // Show banners even while app is in foreground
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    // Handle interactive action buttons
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        switch response.actionIdentifier {
        case actionBlockIP:
            if let ip = userInfo["remoteIP"] as? String {
                DispatchQueue.main.async { self.onBlockIP?(ip) }
            }
        case actionKillProcess:
            if let pid = userInfo["pid"] as? Int,
               let name = userInfo["processName"] as? String {
                DispatchQueue.main.async { self.onKillProcess?(Int32(pid), name) }
            }
        case actionActivateKillSwitch:
            DispatchQueue.main.async { self.onActivateKillSwitch?() }
        default:
            break
        }
        completionHandler()
    }
}
