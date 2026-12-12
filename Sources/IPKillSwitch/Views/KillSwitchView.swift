import SwiftUI

private final class KillSwitchViewModel: ObservableObject {
    @Published var newProfileSSID: String = ""
    @Published var newProfileTrust: NetworkTrustLevel = .trusted
}

struct KillSwitchView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = KillSwitchViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // Hero Status Card
                HStack(spacing: 20) {
                    ZStack {
                        Circle()
                            .fill(heroColor.opacity(0.16))
                            .frame(width: 74, height: 74)
                        Image(systemName: appState.killSwitchActive ? "hand.raised.shield.fill" : (appState.strictVPNOnly ? "lock.shield.fill" : "shield.checkered"))
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundColor(heroColor)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(heroTitle)
                                .font(.title2.bold())
                            Text(heroBadge)
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(heroColor.opacity(0.18))
                                .foregroundColor(heroColor)
                                .clipShape(Capsule())
                        }

                        Text(heroSubtitle)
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
                                    ProgressView().controlSize(.small)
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
                            Text("Panic Hotkey: ⌘⇧K")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            Button("Emergency Flush PF") {
                                Task { await appState.emergencyFlushFirewall() }
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(heroColor.opacity(0.35), lineWidth: 1))

                // Live Bandwidth Chart
                BandwidthChartView(
                    samples: appState.bandwidthHistory,
                    currentUpload: appState.currentUploadRate,
                    currentDownload: appState.currentDownloadRate
                )

                // Live Network, VPN & DNS Leak Test Cards
                HStack(alignment: .top, spacing: 16) {
                    // Public IP & DNS Leak Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Public IP & DNS Leak Test", systemImage: "globe")
                                .font(.headline)
                            Spacer()
                            Button {
                                Task { await appState.runDNSLeakTest() }
                            } label: {
                                if appState.isTestingDNSLeak {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("DNS Test")
                                }
                            }
                            .controlSize(.small)
                            .disabled(appState.isTestingDNSLeak)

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
                        } else if let err = appState.ipCheckError {
                            Text(err)
                                .font(.subheadline)
                                .foregroundColor(.orange)
                        } else {
                            Text(appState.killSwitchActive ? "Blocked (Offline)" : "Fetching IP...")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }

                        if let dns = appState.dnsLeakResult {
                            Divider()
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: dns.isLeakSuspected ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                    .foregroundColor(dns.isLeakSuspected ? .red : .green)
                                Text(dns.summary)
                                    .font(.caption)
                                    .foregroundColor(dns.isLeakSuspected ? .red : .secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    // VPN Tunnel & Instant Path Watcher Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("VPN Tunnel & Wi-Fi", systemImage: "lock.shield")
                                .font(.headline)
                            Spacer()
                            Text("NWPathMonitor")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.15))
                                .foregroundColor(.green)
                                .clipShape(Capsule())
                        }

                        if appState.vpnInterfaces.isEmpty {
                            Text("No Active VPN Detected")
                                .font(.title3.bold())
                                .foregroundColor(.orange)
                            Text("Instant drop detection armed for utun / ipsec / wg interfaces.")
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

                        Divider()

                        HStack {
                            Label(appState.currentSSID ?? "Ethernet / Unknown Wi-Fi", systemImage: "wifi")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            if let profile = appState.activeProfileName {
                                Text(profile)
                                    .font(.caption2.bold())
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                }

                // Passwordless Helper Card
                HStack(spacing: 14) {
                    Image(systemName: appState.isHelperInstalled ? "bolt.circle.fill" : "key.fill")
                        .font(.title2)
                        .foregroundColor(appState.isHelperInstalled ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.isHelperInstalled ? "Passwordless Privileged Helper Active" : "Install Passwordless Helper (Recommended)")
                            .font(.subheadline.bold())
                        Text(appState.isHelperInstalled
                             ? "Auto-Protect, Panic Hotkey (⌘⇧K), and PF firewall updates execute in <50ms without admin password prompts."
                             : "Allows Auto-Protect and Panic Hotkey to lock down your network instantaneously without waiting for a macOS password prompt.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if appState.isHelperInstalled {
                        Button("Uninstall") {
                            Task { await appState.uninstallPasswordlessHelper() }
                        }
                        .controlSize(.small)
                        .disabled(appState.isManagingHelper)
                    } else {
                        Button("Install Helper") {
                            Task { await appState.installPasswordlessHelper() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(appState.isManagingHelper)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                // Kill Switch Automation & Leak Protection Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Kill Switch Automation & Leak Protection", systemImage: "slider.horizontal.3")
                            .font(.headline)
                        Spacer()
                        Button("Apply Changes to PF") {
                            Task { await appState.applyCurrentFirewallRules() }
                        }
                        .controlSize(.small)
                        .disabled(appState.isApplyingFirewall)
                    }

                    Toggle(isOn: $appState.autoProtectEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-Trigger Kill Switch on VPN Drop or IP Leak (Instant NWPathMonitor)")
                                .fontWeight(.medium)
                            Text("Activates macOS Packet Filter immediately when VPN drops or public IP changes.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Toggle(isOn: $appState.strictVPNOnly) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Strict Always-On VPN Lock (Zero-Leak Interface Binding)")
                                .fontWeight(.medium)
                            Text("Locks PF to only allow outbound traffic through active VPN tunnel interfaces (utun/wg) + VPN Server IP.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .onChange(of: appState.strictVPNOnly) { _ in
                        Task { await appState.applyCurrentFirewallRules() }
                    }

                    HStack(spacing: 24) {
                        Toggle("Prevent DNS Leaks (Port 53/853 VPN-only)", isOn: $appState.preventDNSLeaks)
                        Toggle("Block IPv6 Leaks", isOn: $appState.blockIPv6Leaks)
                    }

                    Toggle("Require Active VPN Interface (utun / ipsec / wg)", isOn: $appState.requireActiveVPN)
                        .disabled(!appState.autoProtectEnabled)

                    Toggle("Allow Local Network (LAN: 192.168.x.x, 10.x.x.x)", isOn: $appState.allowLAN)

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

                // Network Profiles & System Preferences Split
                HStack(alignment: .top, spacing: 16) {
                    // Network Profiles Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Wi-Fi Network Profiles", systemImage: "wifi.exclamationmark")
                                .font(.headline)
                            Spacer()
                            Toggle("Auto-Switch", isOn: $appState.autoSwitchProfiles)
                                .toggleStyle(.checkbox)
                                .font(.caption)
                        }

                        HStack(spacing: 8) {
                            TextField("Wi-Fi SSID", text: $vm.newProfileSSID)
                                .textFieldStyle(.roundedBorder)
                            if let ssid = appState.currentSSID, vm.newProfileSSID.isEmpty {
                                Button("Current") { vm.newProfileSSID = ssid }
                                    .controlSize(.small)
                            }
                            Picker("", selection: $vm.newProfileTrust) {
                                ForEach(NetworkTrustLevel.allCases) { level in
                                    Text(level == .trusted ? "Trusted" : "Public").tag(level)
                                }
                            }
                            .frame(width: 90)
                            Button("Save") {
                                let trimmed = vm.newProfileSSID.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                let isTrusted = (vm.newProfileTrust == .trusted)
                                let profile = NetworkProfile(
                                    ssid: trimmed,
                                    trustLevel: vm.newProfileTrust,
                                    allowLAN: isTrusted,
                                    autoProtect: !isTrusted,
                                    strictVPNOnly: !isTrusted,
                                    blockIPv6Leaks: !isTrusted
                                )
                                appState.saveNetworkProfile(profile)
                                vm.newProfileSSID = ""
                            }
                            .controlSize(.small)
                            .disabled(vm.newProfileSSID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if appState.networkProfiles.isEmpty {
                            Text("Add your Home Wi-Fi (Trusted: LAN On) or Public Wi-Fi (Untrusted: LAN Off, Strict VPN & Auto-Protect On).")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(appState.networkProfiles) { profile in
                                HStack {
                                    Circle()
                                        .fill(profile.trustLevel.color)
                                        .frame(width: 8, height: 8)
                                    Text(profile.ssid)
                                        .font(.caption.bold())
                                    Text(profile.trustLevel == .trusted ? "Trusted" : "Public")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Button("Apply") {
                                        appState.applyNetworkProfile(for: profile.ssid)
                                    }
                                    .controlSize(.mini)
                                    Button {
                                        appState.deleteNetworkProfile(profile)
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                    // System & UX Card
                    VStack(alignment: .leading, spacing: 10) {
                        Label("System & Security UX", systemImage: "gearshape.fill")
                            .font(.headline)

                        Toggle("Launch IPKillSwitch at Login", isOn: Binding(
                            get: { appState.launchAtLogin },
                            set: { appState.setLaunchAtLogin($0) }
                        ))
                        Toggle("Global Panic Hotkey (⌘⇧K)", isOn: $appState.panicHotkeyEnabled)
                        Toggle("macOS Threat & Kill Switch Notifications", isOn: $appState.notificationsEnabled)
                        Toggle("Auto-Block Critical Threat IPs (Score ≥ 60)", isOn: $appState.autoBlockCriticalThreats)
                        Toggle("Show Live Speed in Menu Bar", isOn: $appState.showMenuBarSpeed)

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Version: v\(appState.currentVersion)")
                                    .font(.caption.bold())
                                if let latest = appState.latestGitHubVersion {
                                    Text(appState.isUpdateAvailable ? "New version available on GitHub: \(latest)" : "Latest on GitHub: \(latest) (Up to date)")
                                        .font(.caption2)
                                        .foregroundColor(appState.isUpdateAvailable ? .orange : .green)
                                } else {
                                    Text("Latest on GitHub: Checking...")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            Button {
                                Task { await appState.checkForGitHubUpdates() }
                            } label: {
                                if appState.isCheckingUpdate {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Check")
                                }
                            }
                            .controlSize(.mini)
                            .disabled(appState.isCheckingUpdate)
                        }
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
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
                            Text("Inspect GeoIP, SHA-256 hashes, persistence, and VirusTotal lookups in the Threat Monitor tab.")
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
        if appState.killSwitchActive { return .red }
        if appState.strictVPNOnly { return .blue }
        return .green
    }

    private var heroTitle: String {
        if appState.killSwitchActive { return "KILL SWITCH ACTIVE" }
        if appState.strictVPNOnly { return "STRICT VPN LOCK ACTIVE" }
        return "NETWORK MONITORING ACTIVE"
    }

    private var heroBadge: String {
        if appState.killSwitchActive { return "BLOCKING ALL OUTBOUND" }
        if appState.strictVPNOnly { return "VPN-ONLY BINDING" }
        return "NORMAL TRAFFIC"
    }

    private var heroSubtitle: String {
        if appState.killSwitchActive {
            return "All unauthorized outbound connections are blocked via macOS Packet Filter (pf)."
        } else if appState.strictVPNOnly {
            return "Only traffic routed through active VPN interfaces is allowed; direct Wi-Fi/Ethernet leaks are blocked."
        } else {
            return "Your network is open. Enable Kill Switch manually, press ⌘⇧K, or turn on Auto-Protect below."
        }
    }
}
