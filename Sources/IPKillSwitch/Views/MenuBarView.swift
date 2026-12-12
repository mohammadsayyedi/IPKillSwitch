import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: appState.killSwitchActive ? "hand.raised.shield.fill" : "shield.checkered")
                    .foregroundColor(appState.killSwitchActive ? .red : .green)
                Text(appState.killSwitchActive ? "Kill Switch ACTIVE" : "IPKillSwitch v\(appState.currentVersion)")
                    .font(.headline)
                Spacer()
                if appState.isHelperInstalled {
                    Image(systemName: "bolt.fill")
                        .foregroundColor(.green)
                        .help("Passwordless Helper Active")
                }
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
                if let ssid = appState.currentSSID {
                    HStack {
                        Text("Wi-Fi:")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(ssid)
                            .lineLimit(1)
                    }
                }
                HStack {
                    Text("Throughput:")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("↑ \(ByteRateFormatter.format(appState.currentUploadRate))  ↓ \(ByteRateFormatter.format(appState.currentDownloadRate))")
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
                    appState.killSwitchActive ? "Restore Network Access (⌘⇧K)" : "Activate Kill Switch (⌘⇧K)",
                    systemImage: appState.killSwitchActive ? "wifi" : "bolt.shield.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(appState.killSwitchActive ? .green : .red)

            Toggle("Show Speed in Menu Bar", isOn: $appState.showMenuBarSpeed)
                .font(.caption)

            Button("Open Main Window") {
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)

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
