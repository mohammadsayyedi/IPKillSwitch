import SwiftUI

struct MainView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(AppTab.allCases, selection: $appState.selectedTab) { tab in
                    HStack {
                        Label(tab.rawValue, systemImage: tab.icon)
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
                        Text(appState.killSwitchActive ? "Kill Switch Active" : "Monitor Running")
                            .font(.caption.bold())
                    }
                    if let ip = appState.publicIPInfo?.ip {
                        Text("IP: \(ip)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    if let last = appState.lastScanDate {
                        Text("Last scan: \(last, style: .time)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 250)
        } detail: {
            Group {
                switch appState.selectedTab {
                case .activityMap:
                    ActivityMapView()
                case .killSwitch:
                    KillSwitchView()
                case .threatMonitor:
                    ThreatMonitorView()
                case .rules:
                    FirewallRulesView()
                case .logs:
                    LogsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(appState.selectedTab.rawValue)
        }
        .frame(minWidth: 1060, minHeight: 660)
    }
}
