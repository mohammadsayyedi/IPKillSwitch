import SwiftUI

// MARK: - Live Bandwidth & Ping Card

struct LiveSpeedPingCard: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        let lang = appState.language
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    L10n.t("Live Speed & Ping", "سرعت لحظه‌ای و پینگ", lang),
                    systemImage: "speedometer"
                )
                .font(.headline)

                Spacer()

                Button {
                    Task { await appState.refreshPing() }
                } label: {
                    if appState.isCheckingPing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .help(L10n.t("Measure Ping", "تست پینگ", lang))
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(L10n.t("Download", "دانلود", lang), systemImage: "arrow.down.circle.fill")
                        .font(.caption2)
                        .foregroundColor(.green)
                    Text(NetworkDiagnosticsService.formatSpeed(appState.downloadBytesPerSec))
                        .font(.system(.title3, design: .monospaced).bold())
                }

                VStack(alignment: .leading, spacing: 2) {
                    Label(L10n.t("Upload", "آپلود", lang), systemImage: "arrow.up.circle.fill")
                        .font(.caption2)
                        .foregroundColor(.blue)
                    Text(NetworkDiagnosticsService.formatSpeed(appState.uploadBytesPerSec))
                        .font(.system(.title3, design: .monospaced).bold())
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(L10n.t("Ping", "پینگ", lang))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    if let ms = appState.pingMs {
                        Text("\(Int(ms.rounded())) ms")
                            .font(.system(.title3, design: .monospaced).bold())
                            .foregroundColor(pingColor(ms))
                    } else {
                        Text("-- ms")
                            .font(.system(.title3, design: .monospaced).bold())
                            .foregroundColor(.secondary)
                    }
                }
            }

            // Mini Live Bandwidth Sparkline
            SpeedSparklineView(samples: appState.speedHistory)
                .frame(height: 36)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func pingColor(_ ms: Double) -> Color {
        if ms < 60 { return .green }
        if ms < 150 { return .orange }
        return .red
    }
}

private struct SpeedSparklineView: View {
    let samples: [NetworkSpeedSample]

    var body: some View {
        GeometryReader { geo in
            let maxVal = max(
                samples.map { max($0.downloadBytesPerSec, $0.uploadBytesPerSec) }.max() ?? 1024,
                1024
            )
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(nsColor: .windowBackgroundColor).opacity(0.6))

                if samples.count >= 2 {
                    // Download line (green)
                    Path { path in
                        for (idx, sample) in samples.enumerated() {
                            let x = geo.size.width * CGFloat(idx) / CGFloat(max(samples.count - 1, 1))
                            let y = geo.size.height - (CGFloat(sample.downloadBytesPerSec / maxVal) * (geo.size.height - 6)) - 3
                            if idx == 0 {
                                path.move(to: CGPoint(x: x, y: y))
                            } else {
                                path.addLine(to: CGPoint(x: x, y: y))
                            }
                        }
                    }
                    .stroke(Color.green.opacity(0.85), lineWidth: 1.8)

                    // Upload line (blue)
                    Path { path in
                        for (idx, sample) in samples.enumerated() {
                            let x = geo.size.width * CGFloat(idx) / CGFloat(max(samples.count - 1, 1))
                            let y = geo.size.height - (CGFloat(sample.uploadBytesPerSec / maxVal) * (geo.size.height - 6)) - 3
                            if idx == 0 {
                                path.move(to: CGPoint(x: x, y: y))
                            } else {
                                path.addLine(to: CGPoint(x: x, y: y))
                            }
                        }
                    }
                    .stroke(Color.blue.opacity(0.75), lineWidth: 1.5)
                }
            }
        }
    }
}

// MARK: - DNS & IPv6 Leak Check Card

struct LeakCheckCard: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        let lang = appState.language
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    L10n.t("DNS & IPv6 Leak Check", "بررسی نشت DNS و IPv6", lang),
                    systemImage: "checkmark.shield"
                )
                .font(.headline)

                Spacer()

                Button {
                    Task { await appState.runLeakCheck() }
                } label: {
                    if appState.isCheckingLeaks {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .help(L10n.t("Re-run Leak Check", "بررسی مجدد نشت", lang))
            }

            if let report = appState.leakReport {
                // DNS Row
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: report.hasLocalDNS && appState.hasActiveVPN ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundColor(report.hasLocalDNS && appState.hasActiveVPN ? .orange : .green)
                        .font(.caption)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("Active DNS Resolvers:", "سرورهای DNS فعال:", lang))
                            .font(.caption.bold())
                        Text(report.dnsServers.isEmpty ? L10n.t("None detected", "یافت نشد", lang) : report.dnsServers.joined(separator: ", "))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }

                // IPv6 Row
                HStack(alignment: .top, spacing: 6) {
                    let ipv6Risk = report.hasIPv6Exposure && !appState.blockIPv6
                    Image(systemName: ipv6Risk ? "exclamationmark.triangle.fill" : "lock.shield.fill")
                        .foregroundColor(ipv6Risk ? .orange : .green)
                        .font(.caption)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            ipv6Risk
                                ? L10n.t("IPv6 Exposure Detected", "آدرس IPv6 فعال شناسایی شد", lang)
                                : L10n.t("IPv6 Protected / No Public Leak", "IPv6 ایمن / بدون نشت عمومی", lang)
                        )
                        .font(.caption.bold())
                        .foregroundColor(ipv6Risk ? .orange : .primary)

                        if let pub6 = report.publicIPv6Address {
                            Text("Public IPv6: \(pub6)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        } else if !report.localGlobalIPv6Addresses.isEmpty {
                            Text("Global IPv6: \(report.localGlobalIPv6Addresses.first ?? "")")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            } else {
                Text(L10n.t("Running diagnostics...", "در حال بررسی...", lang))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            HStack {
                Toggle(
                    L10n.t("Block IPv6 in PF Firewall", "مسدودسازی IPv6 در فایروال PF", lang),
                    isOn: $appState.blockIPv6
                )
                .font(.caption)

                Spacer()

                Button(L10n.t("Apply", "اعمال", lang)) {
                    Task {
                        await appState.applyCurrentFirewallRules()
                        await appState.runLeakCheck()
                    }
                }
                .controlSize(.small)
                .disabled(appState.isApplyingFirewall)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

// MARK: - Live Currency Rates Card + Quick Converter

private enum ConverterCurrency: String, CaseIterable, Identifiable {
    case cad = "CAD"
    case usd = "USD"
    case toman = "Toman"
    var id: String { rawValue }
}

private final class CurrencyConverterViewModel: ObservableObject {
    @Published var amountText: String = "100"
    @Published var sourceCurrency: ConverterCurrency = .cad
}

struct CurrencyRatesCard: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var conv = CurrencyConverterViewModel()

    var body: some View {
        let lang = appState.language
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    L10n.t("Live Exchange Rates (CAD / USD / Toman)", "نرخ لحظه‌ای ارز (دلار کانادا / آمریکا / تومان)", lang),
                    systemImage: "dollarsign.arrow.circlepath"
                )
                .font(.headline)

                Spacer()

                if let rates = appState.currencyRates {
                    Text("\(L10n.t("Updated:", "بروزرسانی:", lang)) \(rates.fetchedAt, style: .time)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                Button {
                    Task { await appState.refreshCurrencyRates() }
                } label: {
                    if appState.isLoadingCurrency {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .help(L10n.t("Refresh Rates", "بروزرسانی نرخ ارز", lang))
            }

            if let rates = appState.currencyRates {
                HStack(spacing: 12) {
                    rateTile(
                        title: "🇺🇸 USD → 🇨🇦 CAD",
                        value: String(format: "%.4f CAD", rates.usdToCad),
                        sub: String(format: "1 CAD = %.4f USD", rates.cadToUsd)
                    )

                    if let cadToman = rates.cadToToman {
                        rateTile(
                            title: L10n.t("🇨🇦 CAD → 🇮🇷 Toman", "🇨🇦 دلار کانادا (تومان)", lang),
                            value: "\(formatToman(cadToman))",
                            sub: L10n.t("Toman", "تومان", lang)
                        )
                    }

                    if let usdToman = rates.usdToToman {
                        rateTile(
                            title: L10n.t("🇺🇸 USD / USDT → 🇮🇷", "🇺🇸 دلار / تتر (تومان)", lang),
                            value: "\(formatToman(usdToman))",
                            sub: L10n.t("Toman", "تومان", lang)
                        )
                    }

                    if let btc = rates.btcUsd {
                        rateTile(
                            title: "₿ BTC / USD",
                            value: "$\(formatWhole(btc))",
                            sub: "Coinbase Spot"
                        )
                    }
                }

                // Inline Quick Currency Converter (CAD <-> USD <-> Toman)
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: "arrow.left.arrow.right.circle.fill")
                        .foregroundColor(.accentColor)
                    Text(L10n.t("Quick Convert:", "تبدیل سریع:", lang))
                        .font(.caption.bold())
                        .foregroundColor(.secondary)

                    TextField("100", text: $conv.amountText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                        .font(.system(.caption, design: .monospaced))

                    Picker("Source", selection: $conv.sourceCurrency) {
                        ForEach(ConverterCurrency.allCases) { curr in
                            Text(curr.rawValue).tag(curr)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 85)

                    Text("=")
                        .foregroundColor(.secondary)

                    Text(convertedSummary(rates: rates, lang: lang))
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                        .lineLimit(1)

                    Spacer()
                }
            } else if appState.isLoadingCurrency {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("Loading live rates...", "در حال دریافت نرخ ارز...", lang))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } else if let err = appState.currencyError {
                Text(err)
                    .font(.caption)
                    .foregroundColor(.orange)
            } else {
                Text(L10n.t("Rates not loaded", "نرخ ارز بارگذاری نشده", lang))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func rateTile(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.bold())
                .foregroundColor(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(.subheadline, design: .monospaced).bold())
                .textSelection(.enabled)
            Text(sub)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor).opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.15), lineWidth: 1))
    }

    private func formatToman(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value.rounded())) ?? "\(Int(value.rounded()))"
    }

    private func formatWhole(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value.rounded())) ?? "\(Int(value.rounded()))"
    }

    private func convertedSummary(rates: CurrencyRatesInfo, lang: AppLanguage) -> String {
        let clean = conv.amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard let amount = Double(clean), amount >= 0 else {
            return L10n.t("Enter a valid number", "عدد معتبر وارد کنید", lang)
        }
        let usdVal: Double
        switch conv.sourceCurrency {
        case .usd:
            usdVal = amount
        case .cad:
            usdVal = amount * rates.cadToUsd
        case .toman:
            if let usdToman = rates.usdToToman, usdToman > 0 {
                usdVal = amount / usdToman
            } else {
                return L10n.t("Toman rate unavailable", "نرخ تومان در دسترس نیست", lang)
            }
        }
        let cadVal = usdVal * rates.usdToCad
        var parts: [String] = []
        if conv.sourceCurrency != .cad {
            parts.append(String(format: "%.2f CAD", cadVal))
        }
        if conv.sourceCurrency != .usd {
            parts.append(String(format: "%.2f USD", usdVal))
        }
        if conv.sourceCurrency != .toman, let usdToman = rates.usdToToman {
            let tomanVal = usdVal * usdToman
            parts.append("\(formatToman(tomanVal)) \(L10n.t("Toman", "تومان", lang))")
        }
        return parts.joined(separator: "  •  ")
    }
}

// MARK: - System Health Strip Card (CPU / RAM / Battery)

struct SystemHealthStripCard: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        let lang = appState.language
        HStack(spacing: 18) {
            Label(
                L10n.t("System Health", "سلامت سیستم", lang),
                systemImage: "cpu"
            )
            .font(.subheadline.bold())

            Divider().frame(height: 18)

            if let health = appState.systemHealth {
                // CPU
                HStack(spacing: 6) {
                    Text("CPU")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                    ProgressView(value: min(100, health.cpuUsagePercent), total: 100)
                        .frame(width: 60)
                        .tint(health.cpuUsagePercent > 80 ? .red : (health.cpuUsagePercent > 50 ? .orange : .green))
                    Text(String(format: "%.0f%%", health.cpuUsagePercent))
                        .font(.system(.caption, design: .monospaced).bold())
                }

                // RAM
                HStack(spacing: 6) {
                    Text("RAM")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                    ProgressView(value: min(100, health.memoryPercent), total: 100)
                        .frame(width: 60)
                        .tint(health.memoryPercent > 85 ? .red : (health.memoryPercent > 65 ? .orange : .blue))
                    Text(String(format: "%.1f / %.0f GB", health.memoryUsedGB, health.memoryTotalGB))
                        .font(.system(.caption, design: .monospaced).bold())
                }

                // Battery (if MacBook)
                if let batt = health.batteryPercent {
                    HStack(spacing: 5) {
                        Image(systemName: health.isCharging ? "battery.100.bolt" : (batt > 20 ? "battery.75" : "battery.25"))
                            .foregroundColor(health.isCharging ? .green : (batt <= 20 ? .red : .primary))
                        Text("\(batt)%")
                            .font(.system(.caption, design: .monospaced).bold())
                    }
                }
            } else {
                Text(L10n.t("Reading system metrics...", "در حال خواندن اطلاعات سیستم...", lang))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            if let ssid = appState.currentWiFiSSID {
                HStack(spacing: 4) {
                    Image(systemName: "wifi")
                        .foregroundColor(appState.isCurrentWiFiTrusted ? .green : .orange)
                    Text(ssid)
                        .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor).opacity(0.7)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

// MARK: - App Preferences Card (Language, Menu Bar, Notifications, Launch at Login)

struct AppPreferencesCard: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        let lang = appState.language
        VStack(alignment: .leading, spacing: 12) {
            Label(
                L10n.t("App Preferences & System Integration", "تنظیمات برنامه و یکپارچه‌سازی سیستم", lang),
                systemImage: "gearshape.2"
            )
            .font(.headline)

            HStack(spacing: 20) {
                // Language Switcher
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("Interface Language", "زبان رابط کاربری", lang))
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                    Picker("Language", selection: $appState.language) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }

                // Menu Bar Display Mode
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("Menu Bar Display", "نمایش در نوار منو (Menu Bar)", lang))
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                    Picker("Menu Bar Display", selection: $appState.menuBarDisplayMode) {
                        ForEach(MenuBarDisplayMode.allCases) { mode in
                            Text(mode.title(lang)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 190)
                }

                Spacer()
            }

            Divider()

            HStack(spacing: 24) {
                Toggle(
                    L10n.t("macOS Security Notifications (VPN Drop / IP Leak / Critical Threats)", "اعلان‌های سیستم مک (قطع VPN / تغییر IP / تهدید بحرانی)", lang),
                    isOn: $appState.notificationsEnabled
                )

                Spacer()

                Toggle(
                    L10n.t("Launch at Login", "اجرای خودکار هنگام روشن شدن مک", lang),
                    isOn: Binding(
                        get: { appState.launchAtLogin },
                        set: { appState.setLaunchAtLogin($0) }
                    )
                )
            }

            Toggle(
                L10n.t("Global Keyboard Shortcut (⌘⇧K) to toggle Kill Switch anywhere", "کلید میانبر سراسری (⌘⇧K) برای فعال/غیرفعال کردن Kill Switch در کل مک", lang),
                isOn: $appState.globalHotkeyEnabled
            )

            if let msg = appState.launchAtLoginMessage {
                Text(msg)
                    .font(.caption2)
                    .foregroundColor(.orange)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }
}
