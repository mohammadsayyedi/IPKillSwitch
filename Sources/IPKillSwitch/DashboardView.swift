import SwiftUI
import IPKillSwitchCore

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview
    case archive
    case settings

    var id: String { rawValue }
}

final class DashboardViewState: ObservableObject {
    @Published var selectedTab: DashboardTab = .overview
}

struct DashboardView: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var ui = DashboardViewState()

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        VStack(spacing: 0) {
            // Top Navigation Bar
            HStack(spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: statusIcon)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(statusColor)
                    Text("IP Kill Switch")
                        .font(.title3.bold())
                    Text("v\(AppInfo.version)")
                        .font(.caption2.monospaced().weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.16))
                        .foregroundColor(.secondary)
                        .cornerRadius(5)
                }

                Spacer()

                Picker("", selection: $ui.selectedTab) {
                    Label(l10n.t("وضعیت", "Status"), systemImage: "shield.lefthalf.filled")
                        .tag(DashboardTab.overview)
                    Label(l10n.t("آرشیو IP", "IP Archive"), systemImage: "clock.arrow.circlepath")
                        .tag(DashboardTab.archive)
                    Label(l10n.t("تنظیمات", "Settings"), systemImage: "slider.horizontal.3")
                        .tag(DashboardTab.settings)
                }
                .pickerStyle(.segmented)
                .frame(width: 340)

                Spacer()

                Picker("", selection: $coordinator.settings.language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 90)

                Button {
                    coordinator.manualRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(coordinator.isCheckingNow)
                .help(l10n.t("بروزرسانی الان", "Refresh now"))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            // Main Content Area
            Group {
                switch ui.selectedTab {
                case .overview:
                    overviewContent
                case .archive:
                    ArchiveView(coordinator: coordinator)
                case .settings:
                    SettingsView(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 540)
        .environment(\.layoutDirection, coordinator.settings.language.isRTL ? .rightToLeft : .leftToRight)
    }

    private var overviewContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Hero Status Banner
                HStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(statusColor.opacity(0.18))
                            .frame(width: 64, height: 64)
                        Image(systemName: statusIcon)
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(statusColor)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(statusTitle)
                            .font(.title2.bold())
                            .foregroundColor(coordinator.protectionState == .triggered ? .red : .primary)

                        Text(statusDescription)
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        if let reason = coordinator.lastTriggerReason, coordinator.protectionState == .triggered {
                            Text(reason)
                                .font(.callout.weight(.semibold))
                                .foregroundColor(.red)
                                .padding(.top, 2)
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 8) {
                        if coordinator.protectionState == .triggered {
                            Button {
                                coordinator.restoreNetworkAndDisarm()
                            } label: {
                                Label(l10n.t("وصل مجدد اینترنت", "Restore Internet"), systemImage: "checkmark.shield.fill")
                                    .font(.headline)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                            .disabled(coordinator.isBusy)
                        } else {
                            Button {
                                coordinator.toggleArm()
                            } label: {
                                Label(
                                    coordinator.protectionState == .armed
                                    ? l10n.t("غیرفعال کردن محافظت", "Disarm Protection")
                                    : l10n.t("قفل IP و فعال‌سازی کیل سوییچ", "Lock IP & Arm Kill Switch"),
                                    systemImage: coordinator.protectionState == .armed ? "shield.slash.fill" : "shield.checkered"
                                )
                                .font(.headline)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(coordinator.protectionState == .armed ? .orange : .blue)
                            .disabled(coordinator.isBusy)
                        }

                        Text(modeLine)
                            .font(.caption2)
                            .foregroundColor(.secondary)

                        if coordinator.protectionState != .triggered {
                            Button(role: .destructive) {
                                coordinator.triggerManualKillSwitch()
                            } label: {
                                Label(l10n.t("تست دستی کیل سوییچ", "Test Kill Switch"), systemImage: "bolt.fill")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(18)
                .background(statusColor.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(statusColor.opacity(0.35), lineWidth: 1.5)
                )
                .cornerRadius(14)

                // Warning banners
                if coordinator.settings.protectionMode == .vpnLock && !coordinator.isHelperReady {
                    banner(
                        icon: "wrench.and.screwdriver.fill",
                        color: .orange,
                        text: l10n.t(
                            "حالت «قفل VPN» به ابزار فایروال نیاز دارد. از تنظیمات آن را نصب کنید.",
                            "VPN Lock needs the firewall helper. Install it in Settings."
                        )
                    )
                }
                if coordinator.snapshot.ipv6LeakSuspected && coordinator.vpnLockPlan == nil {
                    banner(
                        icon: "drop.triangle.fill",
                        color: .red,
                        text: l10n.t(
                            "ترافیک IPv6 از VPN عبور نمی‌کند و IP واقعی شما را لو می‌دهد. «قفل VPN» این نشت را می‌بندد.",
                            "IPv6 traffic bypasses your VPN and exposes your real IP. VPN Lock closes this leak."
                        )
                    )
                }
                if let warning = coordinator.lastWarning, !warning.isEmpty {
                    banner(icon: "exclamationmark.triangle.fill", color: .yellow, text: warning)
                }

                // Error Banner if any
                if let err = coordinator.lastError, !err.isEmpty {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text(err)
                            .font(.caption)
                        Spacer()
                        Button {
                            coordinator.lastError = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.14))
                    .cornerRadius(8)
                }

                // Network Details Grid
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    metricCard(
                        icon: "globe",
                        color: .blue,
                        title: l10n.t("IP عمومی فعلی", "Current Public IP"),
                        value: coordinator.snapshot.publicIP,
                        subtitle: [coordinator.snapshot.isp, coordinator.snapshot.locationSummary,
                                   coordinator.snapshot.publicIPv6.map { "IPv6: \($0)" } ?? ""]
                            .filter { !$0.isEmpty }
                            .joined(separator: " • "),
                        copyValue: coordinator.snapshot.publicIP
                    )

                    metricCard(
                        icon: "network",
                        color: .indigo,
                        title: l10n.t("IP داخلی و اینترفیس", "Local IP & Interface"),
                        value: coordinator.snapshot.localIPDisplay,
                        subtitle: l10n.t(
                            "فیزیکی: \(coordinator.snapshot.physicalInterface ?? "—") • خروجی: \(coordinator.snapshot.interfaceDisplay)",
                            "Physical: \(coordinator.snapshot.physicalInterface ?? "—") • Egress: \(coordinator.snapshot.interfaceDisplay)"
                        ),
                        copyValue: coordinator.snapshot.localIP
                    )

                    metricCard(
                        icon: "wifi",
                        color: .teal,
                        title: l10n.t("شبکه Wi-Fi", "Wi-Fi Network"),
                        value: coordinator.snapshot.wifiDisplay(l10n),
                        subtitle: coordinator.snapshot.wifiSSID.map { coordinator.settings.trustedWiFiSSIDs.contains($0) } ?? false
                            ? l10n.t("در لیست Wi-Fiهای مجاز", "In Trusted Wi-Fi list")
                            : l10n.t("تغییر شبکه رصد می‌شود", "Monitored for switching"),
                        copyValue: nil
                    )

                    metricCard(
                        icon: coordinator.snapshot.vpnActive ? "lock.shield.fill" : "lock.open.fill",
                        color: coordinator.snapshot.vpnActive ? .green : .secondary,
                        title: l10n.t("وضعیت VPN", "VPN Tunnel Status"),
                        value: coordinator.snapshot.vpnActive
                            ? l10n.t("متصل", "Connected")
                            : l10n.t("غیرفعال", "Not Detected"),
                        subtitle: coordinator.snapshot.ipv6LeakSuspected
                            ? l10n.t("هشدار: IPv6 خارج از VPN است!", "Warning: IPv6 bypasses the VPN!")
                            : (coordinator.snapshot.vpnActive
                                ? ([coordinator.snapshot.activeTunnel ?? ""] + coordinator.snapshot.vpnServerAddresses.map { "→ \($0)" })
                                    .filter { !$0.isEmpty }.joined(separator: " ")
                                : l10n.t("ترافیک از تونل VPN عبور نمی‌کند", "Default route is not through a VPN tunnel")),
                        copyValue: nil
                    )
                }

                // Armed Baseline Card
                if let baseline = coordinator.baselineSnapshot, coordinator.protectionState == .armed {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.fill")
                            .font(.title3)
                            .foregroundColor(.green)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(l10n.t("مبنای قفل شده (Baseline)", "Locked Baseline Snapshot"))
                                .font(.subheadline.weight(.semibold))
                            HStack(spacing: 14) {
                                Text("Public: \(baseline.publicIP)")
                                    .font(.caption.monospaced())
                                    .environment(\.layoutDirection, .leftToRight)
                                Text("Local: \(baseline.localIPDisplay)")
                                    .font(.caption.monospaced())
                                    .environment(\.layoutDirection, .leftToRight)
                                Text("Wi-Fi: \(baseline.wifiDisplay(l10n))")
                                    .font(.caption)
                            }
                            .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(l10n.t("بروزرسانی مبنا", "Re-lock Current")) {
                            coordinator.armProtection()
                        }
                        .disabled(coordinator.isBusy)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(12)
                    .background(Color.green.opacity(0.08))
                    .cornerRadius(10)
                }

                // Active Actions Summary
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(l10n.t("اقدامات فعال کیل سوییچ", "Active Kill Switch Actions"))
                            .font(.headline)
                        Spacer()
                        Button(l10n.t("تغییر تنظیمات", "Configure")) {
                            ui.selectedTab = .settings
                        }
                        .buttonStyle(.link)
                    }

                    HStack(spacing: 10) {
                        actionPill(
                            active: coordinator.vpnLockPlan != nil,
                            icon: "lock.shield.fill",
                            label: l10n.t("قفل VPN", "VPN Lock")
                        )
                        actionPill(
                            active: coordinator.settings.actionBlockFirewall,
                            icon: "flame.fill",
                            label: l10n.t("فایروال مک (pf)", "pf Firewall")
                        )
                        actionPill(
                            active: coordinator.settings.actionTurnOffWiFi,
                            icon: "wifi.slash",
                            label: l10n.t("خاموش کردن Wi-Fi", "Wi-Fi Off")
                        )
                        actionPill(
                            active: coordinator.settings.actionKillApps && !coordinator.settings.targetApps.isEmpty,
                            icon: "xmark.app.fill",
                            label: l10n.t("بستن \(coordinator.settings.targetApps.count) برنامه", "Kill \(coordinator.settings.targetApps.count) Apps")
                        )
                        actionPill(
                            active: coordinator.settings.actionSoundAndNotification,
                            icon: "bell.badge.fill",
                            label: l10n.t("هشدار صوتی", "Alert Sound")
                        )
                    }
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor))
                .cornerRadius(12)

                // Recent Actions Taken (when triggered or restored)
                if !coordinator.lastActionsTaken.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(l10n.t("آخرین عملیات اجرا شده", "Last Executed Actions"))
                            .font(.subheadline.weight(.semibold))
                        ForEach(coordinator.lastActionsTaken, id: \.self) { action in
                            Label(action, systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .cornerRadius(10)
                }
            }
            .padding(18)
        }
    }

    @ViewBuilder
    private func metricCard(icon: String, color: Color, title: String, value: String, subtitle: String, copyValue: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(color)
                Spacer()
                if let copyValue, copyValue != "—" {
                    Button {
                        coordinator.copyToClipboard(copyValue)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("کپی", "Copy"))
                }
            }
            Text(value)
                .font(.title3.monospaced().bold())
                .lineLimit(1)
                .environment(\.layoutDirection, .leftToRight)
            Text(subtitle.isEmpty ? " " : subtitle)
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(12)
    }

    private var modeLine: String {
        let mode = coordinator.activeMode ?? coordinator.settings.protectionMode
        return l10n.t("حالت: ", "Mode: ") + mode.title(lang: coordinator.settings.language)
    }

    @ViewBuilder
    private func banner(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundColor(color)
            Text(text)
                .font(.caption)
            Spacer()
        }
        .padding(10)
        .background(color.opacity(0.14))
        .cornerRadius(8)
    }

    @ViewBuilder
    private func actionPill(active: Bool, icon: String, label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
            Text(label)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(active ? Color.blue.opacity(0.14) : Color.gray.opacity(0.1))
        .foregroundColor(active ? .blue : .secondary)
        .cornerRadius(8)
    }

    private var statusIcon: String {
        switch coordinator.protectionState {
        case .disarmed: return "shield.slash"
        case .armed: return "shield.checkered"
        case .triggered: return "exclamationmark.shield.fill"
        }
    }

    private var statusColor: Color {
        switch coordinator.protectionState {
        case .disarmed: return .gray
        case .armed: return .green
        case .triggered: return .red
        }
    }

    private var statusTitle: String {
        switch coordinator.protectionState {
        case .disarmed: return l10n.t("آماده به کار (محافظت غیرفعال)", "Ready (Protection Disarmed)")
        case .armed: return l10n.t("محافظت فعال است — IP قفل شده", "Armed & Monitoring — IP Locked")
        case .triggered: return l10n.t("هشدار: کیل سوییچ فعال شد!", "ALERT: Kill Switch Triggered!")
        }
    }

    private var statusDescription: String {
        switch coordinator.protectionState {
        case .disarmed: return l10n.t("برای شروع، روی «قفل IP و فعال‌سازی کیل سوییچ» کلیک کنید. آرشیو IP در پس‌زمینه ثبت می‌شود.", "Click 'Lock IP & Arm' to start protection. IP archive is being logged in the background.")
        case .armed:
            if coordinator.vpnLockPlan != nil {
                return l10n.t("فایروال فقط ترافیک داخل VPN را عبور می‌دهد؛ اگر VPN قطع شود هیچ بسته‌ای خارج نمی‌شود.", "The firewall only passes traffic inside the VPN; if the VPN drops, nothing leaves the Mac.")
            }
            return l10n.t("هرگونه تغییر در IP یا شبکه Wi-Fi فوراً اقدامات کیل سوییچ را اجرا می‌کند.", "Any change in IP or Wi-Fi will immediately execute your Kill Switch actions.")
        case .triggered: return l10n.t("ترافیک برای جلوگیری از نشت IP مسدود شد. پس از اطمینان، اینترنت را بازگردانی کنید.", "Traffic was cut to prevent IP leakage. Restore when safe.")
        }
    }
}
