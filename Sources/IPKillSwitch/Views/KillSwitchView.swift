import SwiftUI
import Charts

struct KillSwitchView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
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
                            Text(appState.killSwitchActive ? "KILL SWITCH ACTIVE" : "NETWORK GUARD ACTIVE")
                                .font(.title2.bold())
                            Text(appState.killSwitchActive ? appState.killSwitchMode.rawValue.uppercased() : "REAL-TIME MONITOR")
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(heroColor.opacity(0.18))
                                .foregroundColor(heroColor)
                                .clipShape(Capsule())
                        }

                        Text(appState.killSwitchActive
                             ? appState.killSwitchMode.description
                             : "Real-time NWPathMonitor watching VPN drops (<50ms). Press ⌘⇧K anytime to toggle Kill Switch.")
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
                            .frame(minWidth: 185)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appState.killSwitchActive ? .green : .red)
                        .disabled(appState.isApplyingFirewall)

                        HStack(spacing: 12) {
                            Button("Emergency Flush PF") {
                                Task { await appState.emergencyFlushFirewall() }
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                            .foregroundColor(.secondary)

                            Text("⌘⇧K")
                                .font(.system(.caption2, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.15))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(heroColor.opacity(0.35), lineWidth: 1))

                // Live Network, VPN & Wi-Fi Profile Row
                HStack(spacing: 14) {
                    // Public IP Card
                    VStack(alignment: .leading, spacing: 8) {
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
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            if !info.org.isEmpty {
                                Label(info.org, systemImage: "building.2")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    // VPN Tunnel Status Card
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("VPN Tunnels", systemImage: "lock.shield")
                                .font(.headline)
                            Spacer()
                            Circle()
                                .fill(appState.hasActiveVPN ? Color.green : Color.orange)
                                .frame(width: 9, height: 9)
                        }

                        if appState.vpnInterfaces.isEmpty {
                            Text("No Active VPN")
                                .font(.title3.bold())
                                .foregroundColor(.orange)
                            Text("Monitoring utun / ipsec / wg interfaces in real time.")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(appState.vpnInterfaces) { iface in
                                HStack {
                                    Text(iface.name)
                                        .font(.system(.subheadline, design: .monospaced).bold())
                                        .foregroundColor(.green)
                                    Spacer()
                                    Text(iface.address)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    // Wi-Fi Network Profile Card
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Wi-Fi Profile", systemImage: appState.activeNetworkProfile.icon)
                                .font(.headline)
                            Spacer()
                            Text(appState.activeNetworkProfile == .homeTrusted ? "Trusted" : "Public")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(appState.activeNetworkProfile.color.opacity(0.18))
                                .foregroundColor(appState.activeNetworkProfile.color)
                                .clipShape(Capsule())
                        }

                        if let ssid = appState.currentWiFiSSID {
                            Text(ssid)
                                .font(.subheadline.bold())
                                .lineLimit(1)
                            Button(appState.trustedWiFiSSIDs.contains(ssid) ? "Untrust Wi-Fi" : "Trust This Wi-Fi") {
                                appState.toggleCurrentWiFiTrusted()
                            }
                            .controlSize(.small)
                        } else {
                            Text("Wired / SSID Hidden")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }

                        Toggle("Auto-protect on untrusted Wi-Fi", isOn: $appState.autoSwitchWiFiProfile)
                            .font(.caption2)
                            .toggleStyle(.checkbox)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                }

                // Live Traffic Chart + Built-in Leak Test Row
                HStack(alignment: .top, spacing: 14) {
                    // Live Traffic Chart (Swift Charts)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Live Network Throughput", systemImage: "waveform.path.ecg")
                                .font(.headline)
                            Spacer()
                            HStack(spacing: 10) {
                                Label(NetworkConnection.formatRate(appState.currentUploadRateBps), systemImage: "arrow.up")
                                    .font(.system(.caption, design: .monospaced).bold())
                                    .foregroundColor(.orange)
                                Label(NetworkConnection.formatRate(appState.currentDownloadRateBps), systemImage: "arrow.down")
                                    .font(.system(.caption, design: .monospaced).bold())
                                    .foregroundColor(.blue)
                            }
                        }

                        if appState.trafficHistory.count < 2 {
                            Text("Collecting live bandwidth samples...")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 110)
                        } else {
                            Chart {
                                ForEach(appState.trafficHistory) { sample in
                                    AreaMark(
                                        x: .value("Time", sample.timestamp),
                                        y: .value("Upload KB/s", sample.uploadKBps)
                                    )
                                    .foregroundStyle(.orange.opacity(0.25))
                                    LineMark(
                                        x: .value("Time", sample.timestamp),
                                        y: .value("Upload KB/s", sample.uploadKBps)
                                    )
                                    .foregroundStyle(.orange)

                                    LineMark(
                                        x: .value("Time", sample.timestamp),
                                        y: .value("Download KB/s", sample.downloadKBps)
                                    )
                                    .foregroundStyle(.blue)
                                }
                            }
                            .chartXAxis(.hidden)
                            .chartYAxisLabel("KB/s")
                            .frame(height: 110)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    // Built-in Leak Test Card
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("IPv6 & DNS Leak Test", systemImage: "stethoscope")
                                .font(.headline)
                            Spacer()
                            Button {
                                Task { await appState.runLeakTest() }
                            } label: {
                                if appState.isRunningLeakTest {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Run Test")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(appState.isRunningLeakTest)
                        }

                        if let report = appState.leakTestReport {
                            VStack(alignment: .leading, spacing: 4) {
                                LeakStatusRow(
                                    label: "VPN Tunnel",
                                    status: report.vpnActive ? "Active" : "Not Detected",
                                    isSafe: report.vpnActive
                                )
                                LeakStatusRow(
                                    label: "IPv6 Leak",
                                    status: report.ipv6Exposed ? "Exposed (\(report.ipv6Address ?? ""))" : "Protected",
                                    isSafe: !report.ipv6Exposed
                                )
                                LeakStatusRow(
                                    label: "DNS Resolvers",
                                    status: report.dnsServers.isEmpty ? "None" : report.dnsServers.prefix(2).joined(separator: ", "),
                                    isSafe: !report.dnsLeakWarning
                                )
                                Text(report.summary)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .padding(.top, 2)
                            }
                        } else {
                            Text("Verify whether your IPv6 address or ISP DNS resolvers are leaking outside your VPN tunnel.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
                        }
                    }
                    .frame(width: 310, alignment: .topLeading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                }

                // Kill Switch Mode, Automation & Leak Protection
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Kill Switch Mode & Leak Protection", systemImage: "slider.horizontal.3")
                            .font(.headline)
                        Spacer()
                        Picker("Mode", selection: $appState.killSwitchMode) {
                            ForEach(KillSwitchMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 260)
                    }

                    Toggle(isOn: $appState.autoProtectEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-Trigger Kill Switch on Instant VPN Drop or IP Change")
                                .fontWeight(.medium)
                            Text("Uses macOS NWPathMonitor for sub-50ms detection when your VPN drops.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Divider()

                    HStack(spacing: 24) {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("Require Active VPN Interface", isOn: $appState.requireActiveVPN)
                                .disabled(!appState.autoProtectEnabled)
                            Toggle("Allow Local Network (LAN)", isOn: $appState.allowLAN)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("Block IPv6 Leaks (Drop all inet6)", isOn: $appState.blockIPv6Leaks)
                            Toggle("Block Non-VPN DNS (Port 53 / 853)", isOn: $appState.blockNonVPNDNS)
                        }
                    }
                    .font(.subheadline)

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
                            Text("Allowed VPN Server IP / CIDR (For Reconnect)")
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                            TextField("e.g. 198.51.100.5", text: $appState.allowedVPNEndpointIP)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                // System Integration: Privileged Helper, Login Item, Hotkey & Notifications
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Instant Passwordless Helper", systemImage: "bolt.circle.fill")
                                .font(.headline)
                            Spacer()
                            Text(appState.helperInstalled ? "INSTALLED" : "NOT INSTALLED")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background((appState.helperInstalled ? Color.green : Color.orange).opacity(0.18))
                                .foregroundColor(appState.helperInstalled ? .green : .orange)
                                .clipShape(Capsule())
                        }
                        Text("Installs a scoped root helper so Auto-Protect and Kill Switch apply pfctl rules instantaneously without asking for your password every time.")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        HStack {
                            if appState.helperInstalled {
                                Button("Uninstall Helper") {
                                    Task { await appState.uninstallHelper() }
                                }
                                .controlSize(.small)
                                .disabled(appState.isManagingHelper)
                            } else {
                                Button("Install Passwordless Helper") {
                                    Task { await appState.installHelper() }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(appState.isManagingHelper)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    VStack(alignment: .leading, spacing: 8) {
                        Label("macOS Integration", systemImage: "macwindow")
                            .font(.headline)

                        Toggle("Launch IPKillSwitch at Login", isOn: Binding(
                            get: { appState.launchAtLoginEnabled },
                            set: { appState.toggleLaunchAtLogin($0) }
                        ))
                        .font(.subheadline)

                        Toggle("Global Emergency Hotkey (⌘⇧K)", isOn: $appState.globalHotkeyEnabled)
                            .font(.subheadline)

                        Toggle("Native Threat & VPN Drop Notifications", isOn: $appState.notificationsEnabled)
                            .font(.subheadline)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                }

                // Quick Threat Summary Banner
                if appState.totalThreatCount > 0 {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(appState.totalThreatCount) Suspicious / Critical Outbound Connections Detected")
                                .fontWeight(.semibold)
                            Text("Inspect process forensics, command-line arguments, SHA-256 hashes, and block or kill threats.")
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

private struct LeakStatusRow: View {
    let label: String
    let status: String
    let isSafe: Bool

    var body: some View {
        HStack {
            Image(systemName: isSafe ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(isSafe ? .green : .orange)
                .font(.caption)
            Text(label)
                .font(.caption.bold())
            Spacer()
            Text(status)
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(isSafe ? .secondary : .orange)
                .lineLimit(1)
        }
    }
}
