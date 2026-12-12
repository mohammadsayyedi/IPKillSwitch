import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: appState.killSwitchActive ? "hand.raised.shield.fill" : "shield.checkered")
                    .foregroundColor(appState.killSwitchActive ? .red : .green)
                Text(appState.killSwitchActive ? "Kill Switch ACTIVE" : "IPKillSwitch Active")
                    .font(.headline)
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
                    Text("Active Threats:")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(appState.totalThreatCount)")
                        .fontWeight(.bold)
                        .foregroundColor(appState.totalThreatCount > 0 ? .red : .green)
                }
                HStack {
                    Text("Live Speed:")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("↓ \(TelemetryFormatter.speed(appState.latestMetrics.downloadBytesPerSec))  ↑ \(TelemetryFormatter.speed(appState.latestMetrics.uploadBytesPerSec))")
                        .font(.system(.caption2, design: .monospaced))
                }
                HStack {
                    Text("Today Traffic:")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("↓ \(TelemetryFormatter.bytes(appState.todayTelemetry.downloadBytes))  ↑ \(TelemetryFormatter.bytes(appState.todayTelemetry.uploadBytes))")
                        .font(.system(.caption2, design: .monospaced))
                }
                HStack {
                    Text("System:")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(String(format: "CPU %.0f%% • RAM %.0f%%", appState.latestMetrics.cpuTotalPercent, appState.latestMetrics.ramUsedPercent))
                        .font(.system(.caption2, design: .monospaced))
                }
            }
            .font(.caption)

            Divider()

            Button {
                Task { await appState.setKillSwitch(enabled: !appState.killSwitchActive) }
            } label: {
                Label(
                    appState.killSwitchActive ? "Restore Network Access" : "Activate Kill Switch",
                    systemImage: appState.killSwitchActive ? "wifi" : "bolt.shield.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(appState.killSwitchActive ? .green : .red)

            Button("Open Main Window") {
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)

            Button {
                appState.openUpdateChecker()
            } label: {
                if let release = appState.availableUpdateRelease {
                    Label("Update Available (v\(release.version))", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                } else {
                    Label("Check for Updates...", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .tint(appState.availableUpdateRelease != nil ? .green : nil)

            Divider()

            Button("Quit IPKillSwitch") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.link)
            .foregroundColor(.secondary)
        }
        .padding(12)
        .frame(width: 260)
    }
}
