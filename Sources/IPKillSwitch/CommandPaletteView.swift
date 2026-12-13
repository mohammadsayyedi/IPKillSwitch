import SwiftUI
import AppKit

// MARK: - Global Command Palette (⌘K)

final class CommandPaletteState: ObservableObject {
    @Published var query: String = ""
}

struct CommandPaletteView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Binding var selectedTab: DashboardTab
    @Binding var isPresented: Bool

    @StateObject private var paletteState = CommandPaletteState()

    private var l10n: L10n { coordinator.l10n }

    private struct PaletteItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let color: Color
        let badge: String
        let action: () -> Void
    }

    private var items: [PaletteItem] {
        var result: [PaletteItem] = []
        let q = paletteState.query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. Quick Security Actions
        let killLabel = coordinator.protectionState == .disarmed
            ? l10n.t("فعال‌سازی حفاظت (Arm Kill Switch)", "Arm Kill Switch Protection")
            : l10n.t("غیرفعال‌سازی حفاظت (Disarm)", "Disarm Kill Switch Protection")
        result.append(PaletteItem(
            id: "act-arm",
            title: killLabel,
            subtitle: l10n.t("تغییر وضعیت Kill Switch", "Toggle Kill Switch protection"),
            icon: "shield.lefthalf.filled",
            color: coordinator.protectionState == .disarmed ? .green : .orange,
            badge: "Action",
            action: {
                if coordinator.protectionState == .disarmed {
                    coordinator.armProtection()
                } else {
                    coordinator.disarmProtection()
                }
                isPresented = false
            }
        ))

        result.append(PaletteItem(
            id: "act-refresh",
            title: l10n.t("بروزرسانی کامل شبکه و پروسه‌ها", "Refresh Network & Processes Now"),
            subtitle: l10n.t("اسکن مجدد IP، VPN و اتصالات", "Re-scan IP, VPN, and active connections"),
            icon: "arrow.clockwise",
            color: .blue,
            badge: "Action",
            action: {
                coordinator.manualRefresh()
                Task { await coordinator.activityTrace.refreshNow() }
                isPresented = false
            }
        ))

        // 2. Network Profiles
        for pType in NetworkProfileType.allCases {
            result.append(PaletteItem(
                id: "prof-\(pType.rawValue)",
                title: l10n.t("پروفایل شبکه: \(pType.title(l10n: l10n))", "Switch Network Profile: \(pType.rawValue)"),
                subtitle: coordinator.securityV3.activeProfileType == pType ? l10n.t("فعال", "Currently active") : l10n.t("اعمال قوانین این پروفایل", "Apply profile security rules"),
                icon: pType.icon,
                color: pType.color,
                badge: "Profile",
                action: {
                    coordinator.securityV3.applyProfile(pType, coordinator: coordinator)
                    isPresented = false
                }
            ))
        }

        // 3. Tabs
        let tabs: [(DashboardTab, String, String)] = [
            (.overview, l10n.t("تب وضعیت (Status)", "Tab: Status"), "shield.lefthalf.filled"),
            (.activityMap, l10n.t("تب دیاگرام برنامه‌ها (Activity Map)", "Tab: Activity Map (Trace)"), "point.3.connected.trianglepath.dotted"),
            (.blocker, l10n.t("تب AI و ضد تونل", "Tab: AI & Anti-Tunnel"), "cpu.fill"),
            (.threats, l10n.t("تب تهدیدها و بات", "Tab: Threats & Bots"), "exclamationmark.shield.fill"),
            (.sites, l10n.t("تب DNS و سایت‌ها", "Tab: DNS & Sites"), "antenna.radiowaves.left.and.right"),
            (.traffic, l10n.t("تب ترافیک", "Tab: Traffic"), "chart.xyaxis.line"),
            (.system, l10n.t("تب سیستم و روزانه", "Tab: System & Daily"), "gauge.with.dots.needle.67percent"),
            (.archive, l10n.t("تب آرشیو IP", "Tab: IP Archive"), "clock.arrow.circlepath"),
            (.settings, l10n.t("تب تنظیمات", "Tab: Settings"), "slider.horizontal.3")
        ]
        for (tab, title, icon) in tabs {
            result.append(PaletteItem(
                id: "tab-\(tab.rawValue)",
                title: title,
                subtitle: l10n.t("رفتن به بخش \(title)", "Navigate to \(title)"),
                icon: icon,
                color: .cyan,
                badge: "Tab",
                action: {
                    selectedTab = tab
                    isPresented = false
                }
            ))
        }

        // 4. Running Processes -> Jump directly to Activity Map
        for proc in coordinator.activityTrace.processes.prefix(60) {
            result.append(PaletteItem(
                id: "proc-\(proc.pid)",
                title: "\(proc.name) (PID \(proc.pid))",
                subtitle: proc.executablePath,
                icon: "waveform.path.ecg",
                color: proc.hasNetworkActivity ? Color(red: 0.22, green: 0.74, blue: 0.97) : .secondary,
                badge: proc.hasNetworkActivity ? "🌐 \(proc.networkConnectionCount)" : "Process",
                action: {
                    coordinator.requestedActivityPID = proc.pid
                    selectedTab = .activityMap
                    isPresented = false
                }
            ))
        }

        // 5. Active Remote IPs -> Block directly or inspect
        var seenIPs = Set<String>()
        for conn in coordinator.threatMonitor.connections where !ThreatScannerService.isPrivateOrLocalIP(conn.remoteIP) {
            guard seenIPs.insert(conn.remoteIP).inserted else { continue }
            let isBlocked = coordinator.threatMonitor.blockedIPs.contains(conn.remoteIP)
            let host = conn.remoteHostname.map { " (\($0))" } ?? ""
            result.append(PaletteItem(
                id: "ip-\(conn.remoteIP)",
                title: isBlocked ? "Unblock \(conn.remoteIP)\(host)" : "Block IP \(conn.remoteIP)\(host)",
                subtitle: "\(conn.processName) • Port \(conn.remotePort) • \(conn.protocolType)",
                icon: "hand.raised.fill",
                color: isBlocked ? .green : .red,
                badge: "Firewall",
                action: {
                    Task {
                        if isBlocked {
                            await coordinator.threatMonitor.unblockIP(conn.remoteIP, l10n: l10n)
                        } else {
                            await coordinator.threatMonitor.blockIP(conn.remoteIP, l10n: l10n)
                        }
                    }
                    isPresented = false
                }
            ))
        }

        if q.isEmpty {
            return Array(result.prefix(18))
        }
        return result.filter {
            $0.title.lowercased().contains(q) ||
            $0.subtitle.lowercased().contains(q) ||
            $0.badge.lowercased().contains(q)
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.cyan)
                    TextField(
                        l10n.t("جستجوی برنامه، IP، تب یا دستور سریع... (ESC برای بستن)", "Search process, IP, tab, or quick action... (ESC to close)"),
                        text: $paletteState.query
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .onSubmit {
                        if let first = items.first {
                            first.action()
                        }
                    }

                    Text("⌘K")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(4)
                        .foregroundColor(.secondary)

                    Button {
                        isPresented = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                Divider()

                if items.isEmpty {
                    VStack(spacing: 6) {
                        Text(l10n.t("موردی پیدا نشد.", "No matching results."))
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                    .frame(height: 160)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(items.prefix(30)) { item in
                                Button(action: item.action) {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.icon)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(item.color)
                                            .frame(width: 24, height: 24)
                                            .background(item.color.opacity(0.14))
                                            .cornerRadius(6)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundColor(.primary)
                                                .lineLimit(1)
                                            Text(item.subtitle)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }

                                        Spacer()

                                        Text(item.badge)
                                            .font(.system(size: 10, weight: .semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(item.color.opacity(0.14))
                                            .foregroundColor(item.color)
                                            .cornerRadius(4)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 380)
                }
            }
            .frame(width: 580)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.cyan.opacity(0.35), lineWidth: 1.2))
            .cornerRadius(14)
            .shadow(color: .black.opacity(0.45), radius: 28, x: 0, y: 12)
        }
    }
}

// MARK: - Network Profiles Manager Sheet

struct NetworkProfilesSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var suite: SecuritySuiteV3Controller
    @Environment(\.dismiss) private var dismiss

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(l10n.t("پروفایل‌های هوشمند شبکه", "Smart Network Profiles"), systemImage: "wifi.circle.fill")
                    .font(.headline)
                Spacer()
                Button(l10n.t("بستن", "Done")) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(
                        l10n.t("تغییر خودکار پروفایل بر اساس نام Wi-Fi (SSID)", "Auto-switch profile when Wi-Fi SSID changes"),
                        isOn: $suite.autoSwitchProfilesBySSID
                    )

                    let ssid = coordinator.snapshot.wifiSSID
                    if !ssid.isEmpty && ssid != "—" && ssid != "Wi-Fi Off" {
                        HStack {
                            Image(systemName: "wifi")
                                .foregroundColor(.blue)
                            Text(l10n.t("وای‌فای فعلی: \(ssid)", "Current Wi-Fi: \(ssid)"))
                                .font(.caption.bold())
                            Spacer()
                            ForEach(NetworkProfileType.allCases) { pType in
                                Button(l10n.t("اتصال به \(pType.title(l10n: l10n))", "Bind to \(pType.rawValue)")) {
                                    suite.assignCurrentSSID(ssid, to: pType)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .padding(10)
                        .background(Color.blue.opacity(0.08))
                        .cornerRadius(8)
                    }

                    ForEach($suite.profiles) { $profile in
                        let isActive = suite.activeProfileType == profile.type
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Image(systemName: profile.type.icon)
                                    .foregroundColor(profile.type.color)
                                    .font(.title3)
                                Text(profile.type.title(l10n: l10n))
                                    .font(.headline)
                                if isActive {
                                    Text(l10n.t("فعال", "ACTIVE"))
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(profile.type.color.opacity(0.2))
                                        .foregroundColor(profile.type.color)
                                        .cornerRadius(4)
                                }
                                Spacer()
                                if !isActive {
                                    Button(l10n.t("فعال‌سازی", "Activate")) {
                                        suite.applyProfile(profile.type, coordinator: coordinator)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }

                            if !profile.ssids.isEmpty {
                                Text("SSIDs: " + profile.ssids.joined(separator: ", "))
                                    .font(.caption.monospaced())
                                    .foregroundColor(.secondary)
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Toggle(l10n.t("فعال‌سازی خودکار Kill Switch", "Auto-arm Kill Switch"), isOn: $profile.autoArmKillSwitch)
                                Toggle(l10n.t("پرسش هنگام اتصال برنامه جدید به اینترنت", "Ask on new app internet connection"), isOn: $profile.askOnNewAppConnection)
                                Toggle(l10n.t("نگهبان فایل‌های حساس (.ssh / Keychain / .env)", "Sensitive File Watch (.ssh / Keychain / .env)"), isOn: $profile.sensitiveFileWatch)
                            }
                            .font(.caption)
                            .onChange(of: profile) { updated in
                                suite.updateProfile(updated)
                            }
                        }
                        .padding(12)
                        .background(Color(nsColor: .controlBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(isActive ? profile.type.color.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: isActive ? 1.5 : 1)
                        )
                        .cornerRadius(10)
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 540, height: 520)
    }
}

// MARK: - Per-App Firewall Rules Sheet

struct PerAppRulesSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var suite: SecuritySuiteV3Controller
    @Environment(\.dismiss) private var dismiss

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(l10n.t("فایروال اختصاصی اپلیکیشن‌ها (Per-App Rules)", "Per-App Firewall Rules"), systemImage: "hand.raised.app.fill")
                    .font(.headline)
                Spacer()
                Button(l10n.t("بستن", "Done")) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(16)

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                Toggle(
                    l10n.t("نمایش هشدار Allow / Block هنگام اولین اتصال یک برنامه جدید به اینترنت", "Prompt Allow / Block when a new app connects to the Internet"),
                    isOn: $suite.askOnNewAppConnection
                )
                .font(.subheadline)

                if suite.perAppRules.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 30))
                            .foregroundColor(.secondary)
                        Text(l10n.t("هنوز قانون اختصاصی برای اپلیکیشنی ثبت نشده است.", "No per-app firewall rules yet."))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Text(l10n.t("روی هر برنامه در Activity Map کلیک راست کنید یا دکمه Block App را بزنید.", "Right-click any app in Activity Map or click 'Block App' to add a rule."))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(suite.perAppRules) { rule in
                            HStack(spacing: 10) {
                                Image(systemName: rule.action == .block ? "xmark.shield.fill" : "checkmark.shield.fill")
                                    .foregroundColor(rule.action == .block ? .red : .green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rule.processName)
                                        .font(.subheadline.bold())
                                    Text("\(rule.destination == "*" ? "All Internet" : rule.destination) • \(rule.executablePath)")
                                        .font(.caption2.monospaced())
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(rule.action.rawValue.uppercased())
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background((rule.action == .block ? Color.red : Color.green).opacity(0.18))
                                    .foregroundColor(rule.action == .block ? .red : .green)
                                    .cornerRadius(4)

                                Button {
                                    suite.removePerAppRule(rule)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 560, height: 440)
    }
}

// MARK: - 24-Hour App Behavior Profile Sheet

struct AppBehavior24hSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var suite: SecuritySuiteV3Controller
    let focusProcessName: String?
    @Environment(\.dismiss) private var dismiss

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(l10n.t("گزارش رفتار ۲۴ ساعته اپلیکیشن‌ها", "24-Hour App Behavior Profiles"), systemImage: "chart.bar.doc.horizontal.fill")
                    .font(.headline)
                Spacer()
                Button(l10n.t("بستن", "Done")) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(16)

            Divider()

            if suite.sortedBehaviorRecords.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.badge.questionmark")
                        .font(.system(size: 32))
                        .foregroundColor(.secondary)
                    Text(l10n.t("در حال جمع‌آوری رفتار اپلیکیشن‌ها در ۲۴ ساعت اخیر...", "Collecting 24-hour app behavior metrics..."))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(suite.sortedBehaviorRecords) { rec in
                            let isFocused = focusProcessName?.caseInsensitiveCompare(rec.processName) == .orderedSame
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(rec.processName)
                                        .font(.headline)
                                    if isFocused {
                                        Text(l10n.t("انتخاب‌شده", "SELECTED"))
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.cyan.opacity(0.2))
                                            .foregroundColor(.cyan)
                                            .cornerRadius(4)
                                    }
                                    Spacer()
                                    Text("↑ \(rec.formattedOut)  ↓ \(rec.formattedIn)")
                                        .font(.caption.monospaced().bold())
                                        .foregroundColor(.cyan)
                                }

                                Text(rec.summary(l10n: l10n))
                                    .font(.caption)
                                    .foregroundColor(.primary.opacity(0.9))

                                if !rec.domains.isEmpty {
                                    Text("Domains: " + rec.domains.sorted().prefix(5).joined(separator: ", "))
                                        .font(.caption2.monospaced())
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(12)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(isFocused ? Color.cyan.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: isFocused ? 1.5 : 1)
                            )
                            .cornerRadius(10)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(width: 600, height: 480)
    }
}
