import SwiftUI
import AppKit

@main
struct IPKillSwitchApp: App {
    @StateObject private var appState = AppState()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("IPKillSwitch — Network Guard & Threat Monitor") {
            MainView()
                .environmentObject(appState)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1080, height: 680)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") {
                    appState.openUpdateChecker()
                }
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environmentObject(appState)
        } label: {
            Image(systemName: menuBarIconName)
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarIconName: String {
        if appState.killSwitchActive {
            return "hand.raised.shield.fill"
        } else if appState.criticalCount > 0 {
            return "exclamationmark.shield.fill"
        } else {
            return "shield.lefthalf.filled"
        }
    }
}
