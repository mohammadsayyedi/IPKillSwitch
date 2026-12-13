import Foundation
import UserNotifications

enum NotificationService {
    private static var hasValidBundle: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
    }

    static func requestPermissionIfNeeded() {
        guard hasValidBundle else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func send(title: String, body: String) {
        if hasValidBundle {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: UUID().uuidString,
                content: content,
                trigger: nil
            )
            UNUserNotificationCenter.current().add(request)
        } else {
            // Safe fallback when launched directly via `swift run` without an .app bundle
            let escapedTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
            let escapedBody = body.replacingOccurrences(of: "\"", with: "\\\"")
            let script = "display notification \"\(escapedBody)\" with title \"\(escapedTitle)\""
            Task.detached(priority: .utility) {
                _ = await ShellRunner.run("/usr/bin/osascript", arguments: ["-e", script], timeout: 3.0)
            }
        }
    }
}
