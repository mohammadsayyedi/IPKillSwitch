import Foundation
import UserNotifications

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    static let threatCategoryID = "IPKS_THREAT_ALERT"
    static let actionBlockIP = "IPKS_ACTION_BLOCK_IP"
    static let actionKillProcess = "IPKS_ACTION_KILL_PROCESS"

    var onBlockIPAction: ((String) -> Void)?
    var onKillProcessAction: ((Int32, String) -> Void)?

    private var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    private override init() {
        super.init()
    }

    func setup() {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let blockAction = UNNotificationAction(
            identifier: Self.actionBlockIP,
            title: "Block Remote IP",
            options: [.destructive]
        )
        let killAction = UNNotificationAction(
            identifier: Self.actionKillProcess,
            title: "Kill Process",
            options: [.destructive]
        )
        let threatCategory = UNNotificationCategory(
            identifier: Self.threatCategoryID,
            actions: [blockAction, killAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([threatCategory])
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func sendThreatNotification(connection: NetworkConnection) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = "Critical Outbound Threat: \(connection.processName)"
        let reason = connection.threatReasons.first?.title ?? "Suspicious outbound behavior"
        content.body = "Score \(connection.threatScore)/100 → \(connection.remoteIP):\(connection.remotePort) • \(reason)"
        content.sound = .default
        content.categoryIdentifier = Self.threatCategoryID
        content.userInfo = [
            "remoteIP": connection.remoteIP,
            "pid": Int(connection.pid),
            "processName": connection.processName
        ]

        let req = UNNotificationRequest(identifier: "threat-\(connection.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func sendKillSwitchNotification(active: Bool, reason: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = active ? "Kill Switch ACTIVATED" : "Network Access Restored"
        content.body = reason
        content.sound = active ? .defaultCritical : .default

        let req = UNNotificationRequest(identifier: "killswitch-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        switch response.actionIdentifier {
        case Self.actionBlockIP:
            if let ip = info["remoteIP"] as? String {
                DispatchQueue.main.async {
                    self.onBlockIPAction?(ip)
                }
            }
        case Self.actionKillProcess:
            if let pid = info["pid"] as? Int, let name = info["processName"] as? String {
                DispatchQueue.main.async {
                    self.onKillProcessAction?(Int32(pid), name)
                }
            }
        default:
            break
        }
        completionHandler()
    }
}
