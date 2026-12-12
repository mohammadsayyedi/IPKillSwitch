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
                        } else if tab == .killSwitch && (appState.killSwitchActive || appState.strictVPNOnly) {
                            Text(appState.killSwitchActive ? "ON" : "LOCK")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(appState.killSwitchActive ? Color.red : Color.blue)
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        } else if tab == .persistence && appState.suspiciousPersistenceCount > 0 {
                            Text("\(appState.suspiciousPersistenceCount)")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange)
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        } else if tab == .rules && (!appState.blockedIPs.isEmpty || !appState.blockedDomains.isEmpty) {
                            Text("\(appState.blockedIPs.count + appState.blockedDomains.count)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .tag(tab)
                }
                .listStyle(.sidebar)

                Divider()

                // Compact Status Footer
                VStack(alignment: .leading, spacing: 5) {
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
                    if let ssid = appState.currentSSID {
                        Text("Wi-Fi: \(ssid)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Text("↑ \(ByteRateFormatter.format(appState.currentUploadRate))")
                            .foregroundColor(.orange)
                        Text("↓ \(ByteRateFormatter.format(appState.currentDownloadRate))")
                            .foregroundColor(.blue)
                    }
                    .font(.system(size: 10, design: .monospaced))

                    Divider().padding(.vertical, 2)

                    HStack {
                        Text("v\(appState.currentVersion)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(.secondary)
                        Spacer()
                        if let latest = appState.latestGitHubVersion {
                            if appState.isUpdateAvailable {
                                Button("Update \(latest)") {
                                    appState.openGitHubRepo()
                                }
                                .buttonStyle(.link)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.orange)
                            } else {
                                Text("Latest: \(latest)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.green)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 195, ideal: 220, max: 255)
        } detail: {
            Group {
                switch appState.selectedTab {
                case .killSwitch:
                    KillSwitchView()
                case .threatMonitor:
                    ThreatMonitorView()
                case .persistence:
                    PersistenceView()
                case .rules:
                    FirewallRulesView()
                case .logs:
                    LogsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(appState.selectedTab.rawValue)
        }
        .frame(minWidth: 980, minHeight: 650)
    }
}
