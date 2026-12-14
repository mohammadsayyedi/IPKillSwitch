import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: appState.killSwitchActive ? "hand.raised.shield.fill" : "shield.checkered")
                    .foregroundColor(appState.killSwitchActive ? .red : .green)
                VStack(alignment: .leading, spacing: 1) {
                    Text(appState.killSwitchActive ? "Kill Switch ACTIVE" : "IPKillSwitch v2.0")
                        .font(.headline)
                    Text(appState.killSwitchActive ? appState.killSwitchMode.rawValue : appState.activeNetworkProfile.rawValue)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Public IP:")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(appState.publicIPInfo?.ip ?? (appState.killSwitchActive ? "Blocked" : "Unknown"))
                        .font(.system(.caption, design: .monospaced))
                }
                HStack {
                    Text("VPN Status:")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(appState.hasActiveVPN ? "Connected (\(appState.vpnInterfaces.first?.name ?? ""))" : "Disconnected")
                        .foregroundColor(appState.hasActiveVPN ? .green : .orange)
                }
                HStack {
                    Text("Live Rate:")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("↑ \(NetworkConnection.formatRate(appState.currentUploadRateBps))  ↓ \(NetworkConnection.formatRate(appState.currentDownloadRateBps))")
                        .font(.system(.caption2, design: .monospaced))
                }
                HStack {
                    Text("Active Threats:")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(appState.totalThreatCount)")
                        .fontWeight(.bold)
                        .foregroundColor(appState.totalThreatCount > 0 ? .red : .green)
                }
            }
            .font(.caption)

            Divider()

            Button {
                Task { await appState.setKillSwitch(enabled: !appState.killSwitchActive) }
            } label: {
                Label(
                    appState.killSwitchActive ? "Restore Network Access" : "Activate Kill Switch (⌘⇧K)",
                    systemImage: appState.killSwitchActive ? "wifi" : "bolt.shield.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(appState.killSwitchActive ? .green : .red)

            HStack(spacing: 8) {
                Button("Open Window") {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)

                Button("Leak Test") {
                    appState.selectedTab = .killSwitch
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    Task { await appState.runLeakTest() }
                }
                .buttonStyle(.bordered)
            }

            Divider()

            Button("Quit IPKillSwitch") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.link)
            .foregroundColor(.secondary)
        }
        .padding(12)
        .frame(width: 280)
    }
}
