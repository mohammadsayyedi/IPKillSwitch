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
        .defaultSize(width: 1080, height: 740)

        MenuBarExtra {
            MenuBarView()
                .environmentObject(appState)
        } label: {
            MenuBarLabelView(iconName: menuBarIconName)
                .environmentObject(appState)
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

private struct MenuBarLabelView: View {
    @EnvironmentObject var appState: AppState
    let iconName: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30.0)) { context in
            HStack(spacing: 4) {
                Image(systemName: iconName)
                if let text = appState.menuBarSummaryText(at: context.date) {
                    Text(text)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
            }
        }
    }
}
