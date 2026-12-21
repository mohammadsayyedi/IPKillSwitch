import SwiftUI
import AppKit
import IPKillSwitchCore

enum AppInfo {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
    }

    static var fullVersion: String {
        "v\(version) (\(build))"
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var sharedHideDockWhenClosed: Bool = true
    private var closeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { _ in
            guard AppDelegate.sharedHideDockWhenClosed else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                let hasVisibleNormalWindow = NSApp.windows.contains { win in
                    win.isVisible && win.level == .normal && win.styleMask.contains(.titled)
                }
                if !hasVisibleNormalWindow {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the macOS Menu Bar when the dashboard window is closed
        return false
    }
}

@main
struct IPKillSwitchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var coordinator = AppCoordinator()

    init() {
        // `--diagnose` prints a JSON report and exits before any UI is created.
        Diagnostics.runIfRequested()
    }

    var body: some Scene {
        Window("IP Kill Switch", id: "dashboard") {
            DashboardView(coordinator: coordinator)
        }
        .defaultSize(width: 820, height: 600)

        MenuBarExtra {
            MenuBarView(coordinator: coordinator)
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        switch coordinator.protectionState {
        case .disarmed:
            Image(systemName: "shield.slash")
        case .armed:
            HStack(spacing: 4) {
                Image(systemName: "shield.checkered")
            }
        case .triggered:
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.shield.fill")
                Text("LOCKED")
            }
        }
    }
}
