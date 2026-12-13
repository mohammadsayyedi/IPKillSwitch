import SwiftUI

struct KillSwitchView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        let lang = appState.language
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
                            Text(
                                appState.killSwitchActive
                                    ? L10n.t("KILL SWITCH ACTIVE", "KILL SWITCH فعال است", lang)
                                    : L10n.t("NETWORK MONITORING ACTIVE", "مانیتورینگ شبکه فعال است", lang)
                            )
                            .font(.title2.bold())
                            Text(
                                appState.killSwitchActive
                                    ? L10n.t("BLOCKING ALL OUTBOUND", "مسدودسازی کامل ترافیک خروجی", lang)
                                    : L10n.t("NORMAL TRAFFIC", "ترافیک عادی", lang)
                            )
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(heroColor.opacity(0.18))
                            .foregroundColor(heroColor)
                            .clipShape(Capsule())
                        }

                        Text(
                            appState.killSwitchActive
                                ? L10n.t("All unauthorized outbound connections are blocked via macOS Packet Filter (pf).", "تمام اتصالات خروجی غیرمجاز از طریق فایروال macOS Packet Filter مسدود شده‌اند.", lang)
                                : L10n.t("Your network is open. Enable Kill Switch manually or turn on Auto-Protect below.", "شبکه شما باز است. می‌توانید Kill Switch را به‌صورت دستی یا خودکار فعال کنید.", lang)
                        )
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
                                Text(
                                    appState.killSwitchActive
                                        ? L10n.t("Restore Network", "بازگردانی شبکه", lang)
                                        : L10n.t("Activate Kill Switch", "فعال‌سازی Kill Switch", lang)
                                )
                                .fontWeight(.semibold)
                            }
                            .frame(minWidth: 175)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appState.killSwitchActive ? .green : .red)
                        .disabled(appState.isApplyingFirewall)

                        Button(L10n.t("Emergency Flush PF", "پاکسازی اضطراری فایروال", lang)) {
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

                // Compact System Health Bar (CPU / RAM / Battery / Wi-Fi)
                SystemHealthStripCard()

                // Live Network & VPN Cards
                HStack(spacing: 16) {
                    // Public IP Card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(L10n.t("Public IP & Location", "IP عمومی و موقعیت", lang), systemImage: "globe")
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
                            .help(L10n.t("Refresh Public IP & VPN Status", "بروزرسانی IP و وضعیت VPN", lang))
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
                                Text("\(L10n.t("Updated:", "بروزرسانی:", lang)) \(checkedAt, style: .time)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        } else if let err = appState.ipCheckError {
                            Text(err)
                                .font(.subheadline)
                                .foregroundColor(.orange)
                        } else {
                            Text(
                                appState.killSwitchActive
                                    ? L10n.t("Blocked (Offline)", "مسدود (آفلاین)", lang)
                                    : L10n.t("Fetching IP...", "در حال دریافت IP...", lang)
                            )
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
                            Label(L10n.t("VPN Tunnel Interfaces", "تونل‌های VPN فعال", lang), systemImage: "lock.shield")
                                .font(.headline)
                            Spacer()
                            Circle()
                                .fill(appState.hasActiveVPN ? Color.green : Color.orange)
                                .frame(width: 10, height: 10)
                        }

                        if appState.vpnInterfaces.isEmpty {
                            Text(L10n.t("No Active VPN Detected", "هیچ VPN فعالی شناسایی نشد", lang))
                                .font(.title3.bold())
                                .foregroundColor(.orange)
                            Text(L10n.t("No active utun / ipsec / wg tunnel interface with an IPv4 address.", "هیچ اینترفیس فعال utun / ipsec / wg با آدرس IPv4 وجود ندارد.", lang))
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

                // Live Bandwidth & Ping + DNS/IPv6 Leak Check
                HStack(alignment: .top, spacing: 16) {
                    LiveSpeedPingCard()
                    LeakCheckCard()
                }

                // World Clock & Selectable City Weather (Iran & Canada)
                WorldClockWeatherCard()

                // Live Exchange Rates (CAD / USD / Toman / BTC)
                CurrencyRatesCard()

                // Auto-Protect Configuration Card
                VStack(alignment: .leading, spacing: 14) {
                    Label(L10n.t("Kill Switch Automation & Exceptions", "خودکارسازی و استثناهای Kill Switch", lang), systemImage: "slider.horizontal.3")
                        .font(.headline)

                    Toggle(isOn: $appState.autoProtectEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.t("Auto-Trigger Kill Switch on VPN Drop or IP Leak", "فعال‌سازی خودکار Kill Switch هنگام قطع VPN یا نشت IP", lang))
                                .fontWeight(.medium)
                            Text(L10n.t("Automatically activates macOS Packet Filter when your VPN disconnects or public IP changes.", "در صورت قطع VPN یا تغییر IP عمومی، فایروال macOS را به‌صورت خودکار فعال می‌کند.", lang))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Divider()

                    Toggle(L10n.t("Require Active VPN Interface (utun / ipsec / wg)", "الزام اتصال فعال VPN (utun / ipsec / wg)", lang), isOn: $appState.requireActiveVPN)
                        .disabled(!appState.autoProtectEnabled)

                    Toggle(L10n.t("Allow Local Network (LAN: 192.168.x.x, 10.x.x.x) while Kill Switch is active", "اجازه دسترسی شبکه محلی (LAN) هنگام فعال بودن Kill Switch", lang), isOn: $appState.allowLAN)

                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.t("Trusted Public IP (Optional)", "IP عمومی مورد اعتماد (اختیاری)", lang))
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                            HStack {
                                TextField("e.g. 203.0.113.10", text: $appState.trustedPublicIP)
                                    .textFieldStyle(.roundedBorder)
                                if let currentIP = appState.publicIPInfo?.ip {
                                    Button(L10n.t("Use Current", "IP فعلی", lang)) {
                                        appState.trustedPublicIP = currentIP
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.t("Allowed VPN Server IP (For Reconnect)", "IP مجاز سرور VPN (برای اتصال مجدد)", lang))
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                            TextField("e.g. 198.51.100.5", text: $appState.allowedVPNEndpointIP)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))

                // App Preferences (Language, Menu Bar, Notifications, Launch at Login)
                AppPreferencesCard()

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
