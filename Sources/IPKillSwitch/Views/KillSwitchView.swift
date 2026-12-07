import SwiftUI

struct KillSwitchView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Hero Status Card
                HStack(spacing: 20) {
                    ZStack {
                        Circle()
                            .fill(heroColor.opacity(0.16))
                            .frame(width: 76, height: 76)
                        Image(systemName: appState.killSwitchActive ? "hand.raised.shield.fill" : "shield.checkered")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundColor(heroColor)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(appState.killSwitchActive ? "KILL SWITCH ACTIVE" : "NETWORK MONITORING ACTIVE")
                                .font(.title2.bold())
                            Text(appState.killSwitchActive ? "BLOCKING ALL OUTBOUND" : "NORMAL TRAFFIC")
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(heroColor.opacity(0.18))
                                .foregroundColor(heroColor)
                                .clipShape(Capsule())
                        }

                        Text(appState.killSwitchActive
                             ? "All unauthorized outbound connections are blocked via macOS Packet Filter (pf)."
                             : "Your network is open. Enable Kill Switch manually or turn on Auto-Protect below.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        if let msg = appState.lastFirewallMessage {
                            Text(msg)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                    }

                    Spacer()

                    VStack(spacing: 8) {
                        Button {
                            Task {
                                await appState.setKillSwitch(enabled: !appState.killSwitchActive)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if appState.isApplyingFirewall {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: appState.killSwitchActive ? "wifi" : "bolt.shield.fill")
                                }
                                Text(appState.killSwitchActive ? "Restore Network" : "Activate Kill Switch")
                                    .fontWeight(.semibold)
                            }
                            .frame(minWidth: 175)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appState.killSwitchActive ? .green : .red)
                        .disabled(appState.isApplyingFirewall)

                        Button("Emergency Flush PF") {
                            Task { await appState.emergencyFlushFirewall() }
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    }
                }
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(heroColor.opacity(0.35), lineWidth: 1))

                // Live Network & VPN Cards
                HStack(spacing: 16) {
                    // Public IP Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Public IP & Location", systemImage: "globe")
                                .font(.headline)
                            Spacer()
                            Button {
                                Task { await appState.refreshNetworkStatus() }
                            } label: {
                                if appState.isCheckingIP {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                            }
                            .buttonStyle(.borderless)
                            .help("Refresh Public IP & VPN Status")
                        }

                        if let info = appState.publicIPInfo {
                            Text(info.ip)
                                .font(.system(.title3, design: .monospaced).bold())
                                .textSelection(.enabled)
                            if !info.locationSummary.isEmpty {
                                Label(info.locationSummary, systemImage: "mappin.and.ellipse")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                            if !info.org.isEmpty {
                                Label(info.org, systemImage: "building.2")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            if let checkedAt = appState.lastIPCheckDate {
                                Text("Updated: \(checkedAt, style: .time)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        } else if let err = appState.ipCheckError {
                            Text(err)
                                .font(.subheadline)
                                .foregroundColor(.orange)
                        } else {
                            Text(appState.killSwitchActive ? "Blocked (Offline)" : "Fetching IP...")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    // VPN Tunnel Status Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("VPN Tunnel Interfaces", systemImage: "lock.shield")
                                .font(.headline)
                            Spacer()
                            Circle()
                                .fill(appState.hasActiveVPN ? Color.green : Color.orange)
                                .frame(width: 10, height: 10)
                        }

                        if appState.vpnInterfaces.isEmpty {
                            Text("No Active VPN Detected")
                                .font(.title3.bold())
                                .foregroundColor(.orange)
                            Text("No active utun / ipsec / wg tunnel interface with an IPv4 address.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(appState.vpnInterfaces) { iface in
                                HStack {
                                    Text(iface.name)
                                        .font(.system(.body, design: .monospaced).bold())
                                        .foregroundColor(.green)
                                    Spacer()
                                    Text(iface.address)
                                        .font(.system(.subheadline, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                }

                // Auto-Protect Configuration Card
                VStack(alignment: .leading, spacing: 14) {
                    Label("Kill Switch Automation & Exceptions", systemImage: "slider.horizontal.3")
                        .font(.headline)

                    Toggle(isOn: $appState.autoProtectEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-Trigger Kill Switch on VPN Drop or IP Leak")
                                .fontWeight(.medium)
                            Text("Automatically activates macOS Packet Filter when your VPN disconnects or public IP changes.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Divider()

                    Toggle("Require Active VPN Interface (utun / ipsec / wg)", isOn: $appState.requireActiveVPN)
                        .disabled(!appState.autoProtectEnabled)

                    Toggle("Allow Local Network (LAN: 192.168.x.x, 10.x.x.x) while Kill Switch is active", isOn: $appState.allowLAN)

                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Trusted Public IP (Optional)")
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                            HStack {
                                TextField("e.g. 203.0.113.10", text: $appState.trustedPublicIP)
                                    .textFieldStyle(.roundedBorder)
                                if let currentIP = appState.publicIPInfo?.ip {
                                    Button("Use Current") {
                                        appState.trustedPublicIP = currentIP
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Allowed VPN Server IP (For Reconnect)")
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                            TextField("e.g. 198.51.100.5", text: $appState.allowedVPNEndpointIP)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                // Quick Threat Summary Banner
                if appState.totalThreatCount > 0 {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(appState.totalThreatCount) Suspicious / Critical Outbound Connections Detected")
                                .fontWeight(.semibold)
                            Text("Inspect processes sending unauthorized or untrusted outbound data in the Threat Monitor tab.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("Open Threat Monitor") {
                            appState.selectedTab = .threatMonitor
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.orange.opacity(0.4), lineWidth: 1))
                }
            }
            .padding(20)
        }
    }

    private var heroColor: Color {
        appState.killSwitchActive ? .red : .green
    }
}
