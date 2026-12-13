import SwiftUI
import AppKit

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
        let flag = coordinator.snapshot.countryFlag
        let ip = coordinator.snapshot.publicIP
        let style = coordinator.settings.menuBarDisplayStyle

        HStack(spacing: 4) {
            switch coordinator.protectionState {
            case .disarmed:
                Image(systemName: "shield.slash")
            case .armed:
                Image(systemName: "shield.checkered")
            case .triggered:
                Image(systemName: "exclamationmark.shield.fill")
            }

            if coordinator.protectionState == .triggered {
                Text("LOCKED")
            } else {
                switch style {
                case .iconOnly:
                    EmptyView()
                case .flagOnly:
                    if !flag.isEmpty {
                        Text(flag)
                    }
                case .ipOnly:
                    if ip != "—" {
                        Text(ip)
                    }
                case .iranCanadaTime:
                    Text(coordinator.worldStatus.menuBarTimeString())
                case .citiesWeather:
                    Text(coordinator.worldStatus.menuBarWeatherString())
                case .flagAndIP:
                    let text = [flag, ip != "—" ? ip : ""]
                        .filter { !$0.isEmpty }
                        .joined(separator: " ")
                    if !text.isEmpty {
                        Text(text)
                    }
                }
            }
        }
    }
}
