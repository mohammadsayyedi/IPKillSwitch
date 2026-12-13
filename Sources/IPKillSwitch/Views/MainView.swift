import SwiftUI

struct MainView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        let lang = appState.language
        NavigationSplitView {
            VStack(spacing: 0) {
                List(AppTab.allCases, selection: $appState.selectedTab) { tab in
                    HStack {
                        Label(L10n.tabTitle(tab, lang), systemImage: tab.icon)
                        Spacer()
                        if tab == .threatMonitor && appState.totalThreatCount > 0 {
                            Text("\(appState.totalThreatCount)")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(appState.criticalCount > 0 ? Color.red : Color.orange)
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        } else if tab == .killSwitch && appState.killSwitchActive {
                            Text("ON")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.red)
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        } else if tab == .rules && !appState.blockedIPs.isEmpty {
                            Text("\(appState.blockedIPs.count)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .tag(tab)
                }
                .listStyle(.sidebar)

                Divider()

                // Compact Status Footer
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(appState.killSwitchActive ? Color.red : (appState.totalThreatCount > 0 ? Color.orange : Color.green))
                            .frame(width: 8, height: 8)
                        Text(
                            appState.killSwitchActive
                                ? L10n.t("Kill Switch Active", "Kill Switch فعال", lang)
                                : L10n.t("Monitor Running", "مانیتورینگ فعال", lang)
                        )
                        .font(.caption.bold())
                        Spacer()
                        Button(lang == .english ? "فا" : "EN") {
                            appState.language = (lang == .english) ? .persian : .english
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help(L10n.t("Switch to Persian", "تغییر زبان به انگلیسی", lang))
                    }

                    if let ip = appState.publicIPInfo?.ip {
                        Text("IP: \(ip)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.secondary)
                    }

                    // Live Speed & Ping compact line
                    HStack(spacing: 6) {
                        Text("↓\(NetworkDiagnosticsService.formatSpeed(appState.downloadBytesPerSec, compact: true))")
                            .foregroundColor(.green)
                        Text("↑\(NetworkDiagnosticsService.formatSpeed(appState.uploadBytesPerSec, compact: true))")
                            .foregroundColor(.blue)
                        if let ms = appState.pingMs {
                            Spacer(minLength: 2)
                            Text("\(Int(ms.rounded()))ms")
                                .foregroundColor(.secondary)
                        }
                    }
                    .font(.system(.caption2, design: .monospaced))

                    if let last = appState.lastScanDate {
                        Text("\(L10n.t("Last scan:", "آخرین اسکن:", lang)) \(last, style: .time)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }

                    Divider()
                        .padding(.vertical, 2)

                    CompactClockWeatherView(showCityName: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 225, max: 260)
        } detail: {
            Group {
                switch appState.selectedTab {
                case .killSwitch:
                    KillSwitchView()
                case .threatMonitor:
                    ThreatMonitorView()
                case .rules:
                    FirewallRulesView()
                case .tools:
                    ProToolsView()
                case .logs:
                    LogsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(L10n.tabTitle(appState.selectedTab, lang))
        }
        .frame(minWidth: 960, minHeight: 620)
        .environment(\.layoutDirection, lang.layoutDirection)
    }
}
