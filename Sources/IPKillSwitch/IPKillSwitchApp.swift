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
        .defaultSize(width: 1120, height: 720)

        MenuBarExtra {
            MenuBarView()
                .environmentObject(appState)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: menuBarIconName)
                if appState.showMenuBarSpeed && !appState.killSwitchActive {
                    Text(menuBarSpeedLabel)
                        .font(.system(size: 10, design: .monospaced))
                }
            }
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

    private var menuBarSpeedLabel: String {
        let up = compactRate(appState.currentUploadRate)
        let down = compactRate(appState.currentDownloadRate)
        return "↑\(up) ↓\(down)"
    }

    private func compactRate(_ bps: Double) -> String {
        if bps < 1024 { return "0K" }
        if bps < 1024 * 1024 { return String(format: "%.0fK", bps / 1024) }
        return String(format: "%.1fM", bps / (1024 * 1024))
    }
}
