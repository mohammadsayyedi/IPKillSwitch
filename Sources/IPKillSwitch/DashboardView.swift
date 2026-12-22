import SwiftUI

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview
    case activityMap
    case blocker
    case threats
    case sites
    case traffic
    case system
    case archive
    case settings

    var id: String { rawValue }
}

final class DashboardViewState: ObservableObject {
    @Published var selectedTab: DashboardTab = .overview
    @Published var showProfilesSheet: Bool = false
    @Published var showCommandPalette: Bool = false
}

struct DashboardView: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var ui = DashboardViewState()

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        VStack(spacing: 0) {
            // Top Header Bar
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: statusIcon)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundColor(statusColor)
                        Text("IP Kill Switch")
                            .font(.title3.bold())
                        Text("v\(AppInfo.version)")
                            .font(.caption2.monospaced().weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.14))
                            .foregroundColor(.secondary)
                            .cornerRadius(5)

                        // Compact Live Status Pill
                        HStack(spacing: 5) {
                            Circle()
                                .fill(statusColor)
                                .frame(width: 7, height: 7)
                            Text(statusTitle)
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(statusColor)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(statusColor.opacity(0.12))
                        .clipShape(Capsule())

                        if case .updateAvailable(let info) = coordinator.updateState {
                            Button {
                                ui.selectedTab = .settings
                            } label: {
                                Label(l10n.t("نسخه v\(info.version) آماده است", "v\(info.version) Available"), systemImage: "arrow.down.circle.fill")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.green.opacity(0.16))
                                    .foregroundColor(.green)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(l10n.t("نسخه جدید آماده است! برای دانلود و نصب کلیک کنید", "New update available! Click to download and install"))
                        }
                    }

                    Spacer()

                    // Network Profile Pill (Home / Work / Public Wi-Fi)
                    Button {
                        ui.showProfilesSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: coordinator.securityV3.activeProfileType.icon)
                                .font(.caption2)
                            Text(coordinator.securityV3.activeProfileType.title(l10n: l10n))
                                .font(.caption2.weight(.semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(coordinator.securityV3.activeProfileType.color.opacity(0.14))
                        .foregroundColor(coordinator.securityV3.activeProfileType.color)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(l10n.t("مدیریت پروفایل‌های شبکه (خانه / محل کار / وای‌فای عمومی)", "Manage Network Profiles (Home / Work / Public Wi-Fi)"))

                    // Global Command Palette Button (⌘K)
                    Button {
                        ui.showCommandPalette.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption2)
                            Text("⌘K")
                                .font(.caption2.monospaced().weight(.semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.14))
                        .foregroundColor(.primary)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("k", modifiers: .command)
                    .help(l10n.t("جستجوی سریع سراسری (⌘K)", "Global Command Palette (⌘K)"))

                    Picker("", selection: $coordinator.settings.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 92)

                    Button {
                        coordinator.manualRefresh()
                    } label: {
                        Label(l10n.t("بروزرسانی", "Refresh"), systemImage: "arrow.clockwise")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(coordinator.isCheckingNow)
                    .help(l10n.t("بروزرسانی الان", "Refresh now"))
                }

                // Clean Pill Navigation Tab Bar
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        navTabButton(.overview, title: l10n.t("وضعیت", "Status"), icon: "shield.lefthalf.filled")
                        navTabButton(.activityMap, title: l10n.t("دیاگرام برنامه‌ها", "Activity Map"), icon: "point.3.connected.trianglepath.dotted")
                        navTabButton(.blocker, title: l10n.t("AI و ضد تونل", "AI & Anti-Tunnel"), icon: "cpu.fill")
                        navTabButton(
                            .threats,
                            title: l10n.t("تهدیدها و بات", "Threats & Bots"),
                            icon: "exclamationmark.shield.fill",
                            badgeCount: coordinator.threatMonitor.totalThreatCount,
                            badgeColor: coordinator.threatMonitor.criticalCount > 0 ? .red : .orange
                        )
                        navTabButton(.sites, title: l10n.t("DNS و سایت‌ها", "DNS & Sites"), icon: "antenna.radiowaves.left.and.right")
                        navTabButton(.traffic, title: l10n.t("ترافیک", "Traffic"), icon: "chart.xyaxis.line")
                        navTabButton(.system, title: l10n.t("سیستم و روزانه", "System & Daily"), icon: "gauge.with.dots.needle.67percent")
                        navTabButton(.archive, title: l10n.t("آرشیو IP", "IP Archive"), icon: "clock.arrow.circlepath")
                        navTabButton(.settings, title: l10n.t("تنظیمات", "Settings"), icon: "slider.horizontal.3")
                    }
                    .padding(3)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.85))
                    .cornerRadius(10)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                    )
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            // Monitor-Only IP / Country Change Alert Banner (visible across all tabs)
            if let banner = coordinator.activeIPChangeBanner {
                HStack(spacing: 12) {
                    Image(systemName: banner.countryChanged ? "exclamationmark.triangle.fill" : "bell.badge.fill")
                        .font(.title3)
                        .foregroundColor(banner.countryChanged ? .red : .orange)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            banner.countryChanged
                            ? l10n.t("⚠️ تغییر کشور و IP تشخیص داده شد (حالت فقط هشدار)", "⚠️ Country & Public IP Changed (Monitor-Only)")
                            : l10n.t("🔔 تغییر IP عمومی تشخیص داده شد (حالت فقط هشدار)", "🔔 Public IP Changed (Monitor-Only)")
                        )
                        .font(.caption.weight(.bold))
                        .foregroundColor(banner.countryChanged ? .red : .orange)

                        HStack(spacing: 6) {
                            Text("\(banner.oldFlag) \(banner.oldIP) → \(banner.newFlag) \(banner.newIP)")
                                .font(.caption.monospaced().weight(.semibold))
                                .environment(\.layoutDirection, .leftToRight)
                            if !banner.newCountry.isEmpty {
                                Text("(\(banner.newCountry)\(banner.isp.isEmpty ? "" : " • \(banner.isp)"))")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer()

                    if coordinator.protectionState == .disarmed {
                        Button(l10n.t("قفل روی این IP", "Lock Current IP")) {
                            coordinator.armProtection()
                            coordinator.dismissIPChangeBanner()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    Button {
                        coordinator.dismissIPChangeBanner()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("بستن هشدار", "Dismiss alert"))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background((banner.countryChanged ? Color.red : Color.orange).opacity(0.14))
                Divider()
            }

            // Main Content Area
            Group {
                switch ui.selectedTab {
                case .overview:
                    overviewContent
                case .activityMap:
                    ActivityMapView(coordinator: coordinator, vm: coordinator.activityTrace)
                case .blocker:
                    ServiceBlockerView(coordinator: coordinator, blocker: coordinator.serviceBlocker)
                case .threats:
                    ThreatMonitorView(coordinator: coordinator, monitor: coordinator.threatMonitor)
                case .sites:
                    SitePingView(coordinator: coordinator)
                case .traffic:
                    TrafficView(coordinator: coordinator)
                case .system:
                    SystemTelemetryView(coordinator: coordinator, telemetry: coordinator.systemTelemetry)
                case .archive:
                    ArchiveView(coordinator: coordinator)
                case .settings:
                    SettingsView(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 1020, minHeight: 620)
        .environment(\.layoutDirection, coordinator.settings.language.isRTL ? .rightToLeft : .leftToRight)
        .sheet(isPresented: $ui.showProfilesSheet) {
            NetworkProfilesSheet(coordinator: coordinator, suite: coordinator.securityV3)
        }
        .overlay {
            if ui.showCommandPalette {
                CommandPaletteView(
                    coordinator: coordinator,
                    selectedTab: $ui.selectedTab,
                    isPresented: $ui.showCommandPalette
                )
            }
        }
        .onChange(of: coordinator.requestedActivityPID) { newPID in
            if newPID != nil {
                ui.selectedTab = .activityMap
            }
        }
        .onAppear {
            coordinator.updateDashboardVisibility(visible: true, tab: ui.selectedTab)
        }
        .onDisappear {
            coordinator.updateDashboardVisibility(visible: false, tab: ui.selectedTab)
        }
        .onChange(of: ui.selectedTab) { newTab in
            coordinator.updateDashboardVisibility(visible: true, tab: newTab)
        }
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
                        }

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
                        value: coordinator.snapshot.countryFlag.isEmpty
                            ? coordinator.snapshot.publicIP
                            : "\(coordinator.snapshot.countryFlag) \(coordinator.snapshot.publicIP)",
                        subtitle: [coordinator.snapshot.isp, coordinator.snapshot.locationSummary]
                            .filter { !$0.isEmpty }
                            .joined(separator: " • "),
                        copyValue: coordinator.snapshot.publicIP
                    )

                    metricCard(
                        icon: "network",
                        color: .indigo,
                        title: l10n.t("IP داخلی و اینترفیس", "Local IP & Interface"),
                        value: coordinator.snapshot.localIP,
                        subtitle: l10n.t("اینترفیس فعال: \(coordinator.snapshot.interfaceName)", "Active interface: \(coordinator.snapshot.interfaceName)"),
                        copyValue: coordinator.snapshot.localIP
                    )

                    metricCard(
                        icon: "point.3.connected.trianglepath.dotted",
                        color: .orange,
                        title: l10n.t("روتر / Gateway", "Default Gateway"),
                        value: coordinator.snapshot.gatewayIP,
                        subtitle: l10n.t("تغییر روتر داخلی رصد می‌شود", "Monitored for router switching"),
                        copyValue: coordinator.snapshot.gatewayIP
                    )

                    metricCard(
                        icon: "server.rack",
                        color: .purple,
                        title: l10n.t("سرورهای DNS", "DNS Servers"),
                        value: coordinator.snapshot.dnsSummary,
                        subtitle: l10n.t("تشخیص نشت و تغییر DNS", "Monitored for DNS leaks"),
                        copyValue: coordinator.snapshot.dnsSummary
                    )

                    metricCard(
                        icon: "wifi",
                        color: .teal,
                        title: l10n.t("شبکه Wi-Fi", "Wi-Fi Network"),
                        value: coordinator.snapshot.wifiSSID,
                        subtitle: coordinator.settings.trustedWiFiSSIDs.contains(coordinator.snapshot.wifiSSID)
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
                        subtitle: coordinator.snapshot.vpnActive
                            ? coordinator.snapshot.vpnInterfaces.joined(separator: ", ")
                            : l10n.t("تونل فعالی یافت نشد", "No active utun/ppp IPv4 tunnel"),
                        copyValue: nil
                    )

                    metricCard(
                        icon: "arrow.triangle.branch",
                        color: coordinator.snapshot.systemProxy.isActive ? .cyan : .secondary,
                        title: l10n.t("پروکسی سیستم (SOCKS5 / HTTP)", "System Proxy (SOCKS5 / HTTP)"),
                        value: coordinator.snapshot.systemProxy.isActive
                            ? coordinator.snapshot.systemProxy.summary
                            : l10n.t("خاموش", "Off"),
                        subtitle: coordinator.settings.triggerOnSystemProxyChange
                            ? l10n.t("کیل سوییچ روی تغییر/قطع پروکسی فعال است", "Kill switch armed for proxy drops/changes")
                            : l10n.t("برای V2Ray/Clash بدون TUN در تنظیمات قابل قفل است", "Monitorable for non-TUN V2Ray/Clash in Settings"),
                        copyValue: coordinator.snapshot.systemProxy.isActive ? coordinator.snapshot.systemProxy.summary : nil
                    )

                    reputationCard
                }

                // Iran & Canada Live World Clock, Jalali Calendar, Selectable City Weather & Planner
                WorldClockWeatherCard(coordinator: coordinator, status: coordinator.worldStatus)

                // Live Exchange Rates (CAD / USD / Toman / BTC), Quick Converter & One-Click DNS Switcher
                CurrencyAndQuickDNSCard(coordinator: coordinator, status: coordinator.worldStatus)

                // Quick Leak Audit Card (IPv6 / Proxy Consistency / Open Ports)
                quickLeakAuditCard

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
                                Text("Local: \(baseline.localIP)")
                                    .font(.caption.monospaced())
                                    .environment(\.layoutDirection, .leftToRight)
                                Text("Wi-Fi: \(baseline.wifiSSID)")
                                    .font(.caption)
                            }
                            .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(l10n.t("بروزرسانی مبنا", "Re-lock Current")) {
                            coordinator.armProtection()
                        }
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
                            active: coordinator.settings.actionBlockFirewall,
                            icon: "flame.fill",
                            label: coordinator.strictVPNOnlyActive
                                ? l10n.t("VPN-Only Zero-Leak فعال", "VPN-Only Zero-Leak ON")
                                : l10n.t("فایروال مک (pf)", "pf Firewall")
                        )
                        actionPill(
                            active: coordinator.settings.blockIPv6InFirewall,
                            icon: "6.circle.fill",
                            label: l10n.t("مسدودسازی IPv6", "Block IPv6")
                        )
                        actionPill(
                            active: coordinator.settings.requireTouchIDToUnlock,
                            icon: "touchid",
                            label: l10n.t("قفل Touch ID", "Touch ID Lock")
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
        case .armed: return l10n.t("هرگونه تغییر در IP یا شبکه Wi-Fi فوراً اقدامات کیل سوییچ را اجرا می‌کند.", "Any change in IP or Wi-Fi will immediately execute your Kill Switch actions.")
        case .triggered: return l10n.t("ترافیک برای جلوگیری از نشت IP مسدود شد. پس از اطمینان، اینترنت را بازگردانی کنید.", "Traffic was cut to prevent IP leakage. Restore when safe.")
        }
    }

    @ViewBuilder
    private var reputationCard: some View {
        let rep = coordinator.snapshot.reputation
        let riskColor: Color = {
            guard let rep else { return .secondary }
            switch rep.riskLevel {
            case .low: return .green
            case .medium: return .orange
            case .high: return .red
            }
        }()

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundColor(riskColor)
                Text(l10n.t("اعتبار IP (Fraud / Reputation)", "IP Reputation / Fraud Score"))
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)
                Spacer()
                if let rep, rep.type != .unknown {
                    Text("\(rep.riskLevel.title(lang: coordinator.settings.language)) • \(rep.fraudScore)/100")
                        .font(.caption2.monospaced().weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(riskColor.opacity(0.16))
                        .foregroundColor(riskColor)
                        .cornerRadius(5)
                }
            }

            Text(rep?.type.title(lang: coordinator.settings.language) ?? l10n.t("در حال بررسی...", "Checking..."))
                .font(.system(.headline, design: .rounded))
                .foregroundColor(rep == nil ? .secondary : riskColor)
                .lineLimit(1)

            Text(rep?.note(lang: coordinator.settings.language) ?? l10n.t("تشخیص Residential در برابر Datacenter/Proxy", "Detects Residential vs Datacenter/Proxy"))
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(10)
    }

    @ViewBuilder
    private var quickLeakAuditCard: some View {
        let report = coordinator.leakAuditReport
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass.circle.fill")
                    .foregroundColor(.blue)
                    .font(.headline)
                Text(l10n.t("تست سریع نشت (IPv6 / همخوانی پروکسی / پورت باز)", "Quick Leak Audit (IPv6 / Proxy Match / Open Ports)"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let ts = report.checkedAt {
                    Text(ts, style: .time)
                        .font(.caption2.monospaced())
                        .foregroundColor(.secondary)
                }
                Button {
                    coordinator.runQuickLeakAudit()
                } label: {
                    if report.isRunning {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(l10n.t("در حال تست...", "Auditing..."))
                        }
                    } else {
                        Label(l10n.t("تست سریع الان", "Run Quick Audit"), systemImage: "play.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(report.isRunning)
            }

            HStack(spacing: 10) {
                auditBadge(
                    title: l10n.t("نشت IPv6 / WebRTC", "IPv6 / WebRTC Leak"),
                    status: report.ipv6Status,
                    detail: coordinator.settings.language == .persian ? report.ipv6DetailFA : report.ipv6DetailEN
                )
                auditBadge(
                    title: l10n.t("همخوانی پروکسی با IP", "Proxy ↔ IP Match"),
                    status: report.proxyStatus,
                    detail: coordinator.settings.language == .persian ? report.proxyDetailFA : report.proxyDetailEN
                )
                auditBadge(
                    title: l10n.t("پورت‌های باز شبکه", "Open LAN Ports"),
                    status: report.portsStatus,
                    detail: coordinator.settings.language == .persian ? report.portsDetailFA : report.portsDetailEN
                )
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(10)
    }

    @ViewBuilder
    private func auditBadge(title: String, status: AuditItemStatus, detail: String) -> some View {
        let color: Color = {
            switch status {
            case .pass: return .green
            case .warn: return .orange
            case .fail: return .red
            case .unknown: return .secondary
            }
        }()
        let icon: String = {
            switch status {
            case .pass: return "checkmark.circle.fill"
            case .warn: return "exclamationmark.triangle.fill"
            case .fail: return "xmark.octagon.fill"
            case .unknown: return "questionmark.circle"
            }
        }()

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .foregroundColor(color)
                    .font(.caption)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            Text(detail)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.08))
        .cornerRadius(8)
    }

    @ViewBuilder
    private func navTabButton(
        _ tab: DashboardTab,
        title: String,
        icon: String,
        badgeCount: Int = 0,
        badgeColor: Color = .orange
    ) -> some View {
        let isSelected = ui.selectedTab == tab
        Button {
            withAnimation(.easeInOut(duration: 0.14)) {
                ui.selectedTab = tab
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(isSelected ? Color.white.opacity(0.24) : badgeColor.opacity(0.2))
                        .foregroundColor(isSelected ? .white : badgeColor)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundColor(isSelected ? .white : .primary)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? Color.accentColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
