import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        let lang = appState.language
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: appState.killSwitchActive ? "hand.raised.shield.fill" : "shield.checkered")
                    .foregroundColor(appState.killSwitchActive ? .red : .green)
                Text(
                    appState.killSwitchActive
                        ? L10n.t("Kill Switch ACTIVE", "Kill Switch فعال است", lang)
                        : L10n.t("IPKillSwitch Active", "IPKillSwitch فعال", lang)
                )
                .font(.headline)
                Spacer()
                Button(lang == .english ? "فا" : "EN") {
                    appState.language = (lang == .english) ? .persian : .english
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L10n.t("Public IP:", "IP عمومی:", lang))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(appState.publicIPInfo?.ip ?? (appState.killSwitchActive ? L10n.t("Blocked", "مسدود", lang) : L10n.t("Unknown", "نامشخص", lang)))
                        .font(.system(.caption, design: .monospaced))
                }
                HStack {
                    Text(L10n.t("VPN Status:", "وضعیت VPN:", lang))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(
                        appState.hasActiveVPN
                            ? "\(L10n.t("Connected", "متصل", lang)) (\(appState.vpnInterfaces.first?.name ?? ""))"
                            : L10n.t("Disconnected", "قطع", lang)
                    )
                    .foregroundColor(appState.hasActiveVPN ? .green : .orange)
                }
                HStack {
                    Text(L10n.t("Speed / Ping:", "سرعت / پینگ:", lang))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("↓\(NetworkDiagnosticsService.formatSpeed(appState.downloadBytesPerSec, compact: true)) ↑\(NetworkDiagnosticsService.formatSpeed(appState.uploadBytesPerSec, compact: true))\(appState.pingMs.map { " • \(Int($0.rounded()))ms" } ?? "")")
                        .font(.system(.caption2, design: .monospaced))
                }
                HStack {
                    Text(L10n.t("Active Threats:", "تهدیدهای فعال:", lang))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(appState.totalThreatCount)")
                        .fontWeight(.bold)
                        .foregroundColor(appState.totalThreatCount > 0 ? .red : .green)
                }
            }
            .font(.caption)

            Divider()

            CompactClockWeatherView(showCityName: true)

            Divider()

            // Quick Menu Bar Display Selector
            HStack {
                Text(L10n.t("Menu Bar:", "نوار منو:", lang))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
                Picker("Menu Bar", selection: $appState.menuBarDisplayMode) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.title(lang)).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(width: 140)
            }

            Button {
                Task { await appState.setKillSwitch(enabled: !appState.killSwitchActive) }
            } label: {
                Label(
                    appState.killSwitchActive
                        ? L10n.t("Restore Network Access", "بازگردانی دسترسی شبکه", lang)
                        : L10n.t("Activate Kill Switch", "فعال‌سازی Kill Switch", lang),
                    systemImage: appState.killSwitchActive ? "wifi" : "bolt.shield.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(appState.killSwitchActive ? .green : .red)

            Button(L10n.t("Open Main Window", "باز کردن پنجره اصلی", lang)) {
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)

            Divider()

            Button(L10n.t("Quit IPKillSwitch", "خروج از برنامه", lang)) {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.link)
            .foregroundColor(.secondary)
        }
        .padding(12)
        .frame(width: 280)
        .environment(\.layoutDirection, lang.layoutDirection)
    }
}
