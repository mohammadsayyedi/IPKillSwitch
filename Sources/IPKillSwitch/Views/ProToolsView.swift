import SwiftUI
import AppKit
import UniformTypeIdentifiers

private final class ProToolsViewModel: ObservableObject {
    @Published var newAutoQuitApp: String = ""
    @Published var newPingHost: String = ""
    @Published var backupStatusMessage: String? = nil
    @Published var backupIsError: Bool = false
}

struct ProToolsView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = ProToolsViewModel()

    var body: some View {
        let lang = appState.language
        ScrollView {
            VStack(spacing: 18) {
                // Row 1: Top Bandwidth Apps + Service Ping Matrix
                HStack(alignment: .top, spacing: 16) {
                    topBandwidthCard(lang: lang)
                    pingMatrixCard(lang: lang)
                }

                // Row 2: One-Click DNS Switcher + Trusted Wi-Fi Guard
                HStack(alignment: .top, spacing: 16) {
                    dnsSwitcherCard(lang: lang)
                    wifiGuardCard(lang: lang)
                }

                // Row 3: App Auto-Quit on VPN Drop + Backup & Global Hotkey
                HStack(alignment: .top, spacing: 16) {
                    autoQuitAppsCard(lang: lang)
                    backupAndHotkeyCard(lang: lang)
                }
            }
            .padding(20)
        }
    }

    // MARK: - 1. Top Bandwidth Consumers

    private func topBandwidthCard(lang: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    L10n.t("Top Bandwidth Consumers", "پرمصرف‌ترین برنامه‌های شبکه", lang),
                    systemImage: "chart.bar.xaxis"
                )
                .font(.headline)
                Spacer()
                Button {
                    Task { await appState.performConnectionScan() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
            }

            let topApps = appState.topBandwidthApps
            if topApps.isEmpty {
                Text(L10n.t("No active process traffic sampled yet.", "هنوز مصرف شبکه‌ای ثبت نشده است.", lang))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
            } else {
                let maxBytes = Double(max(topApps.first?.totalBytes ?? 1, 1))
                VStack(spacing: 10) {
                    ForEach(topApps) { app in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(app.processName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text("PID \(app.pid)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text("↑\(app.formattedOut)  ↓\(app.formattedIn)")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                                Button {
                                    appState.revealInFinder(path: app.executablePath)
                                } label: {
                                    Image(systemName: "folder")
                                        .font(.caption2)
                                }
                                .buttonStyle(.borderless)
                                .help(L10n.t("Reveal in Finder", "نمایش در Finder", lang))

                                Button {
                                    Task { await appState.killProcess(pid: app.pid, name: app.processName) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundColor(.red.opacity(0.8))
                                }
                                .buttonStyle(.borderless)
                                .help(L10n.t("Terminate Process", "بستن برنامه", lang))
                            }

                            ProgressView(value: Double(app.totalBytes), total: maxBytes)
                                .tint(.accentColor)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    // MARK: - 2. Service Reachability / Ping Matrix

    private func pingMatrixCard(lang: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    L10n.t("Service Reachability & Ping Matrix", "تست دسترسی و پینگ سرویس‌ها", lang),
                    systemImage: "dot.radiowaves.left.and.right"
                )
                .font(.headline)
                Spacer()
                Button {
                    Task { await appState.runPingMatrix() }
                } label: {
                    if appState.isRunningPingMatrix {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
            }

            VStack(spacing: 6) {
                ForEach(appState.pingTargets) { item in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(item.isReachable ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                        Text(item.name)
                            .font(.subheadline.weight(.medium))
                        Text("(\(item.host))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Spacer()
                        if let ms = item.latencyMs {
                            Text("\(Int(ms.rounded())) ms")
                                .font(.system(.caption, design: .monospaced).bold())
                                .foregroundColor(ms < 80 ? .green : (ms < 180 ? .orange : .red))
                        } else {
                            Text(L10n.t("Unreachable", "غیرقابل دسترس", lang))
                                .font(.caption2.bold())
                                .foregroundColor(.red)
                        }
                        if item.isCustom {
                            Button {
                                appState.removeCustomPingHost(item.host)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }

            Divider()

            HStack(spacing: 8) {
                TextField(
                    L10n.t("Add host (e.g. openai.com)", "افزودن آدرس (مثلاً openai.com)", lang),
                    text: $vm.newPingHost
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    appState.addCustomPingHost(vm.newPingHost)
                    vm.newPingHost = ""
                }
                Button(L10n.t("Add", "افزودن", lang)) {
                    appState.addCustomPingHost(vm.newPingHost)
                    vm.newPingHost = ""
                }
                .controlSize(.small)
                .disabled(vm.newPingHost.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    // MARK: - 3. One-Click DNS Switcher

    private func dnsSwitcherCard(lang: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    L10n.t("One-Click DNS Switcher", "تغییر سریع DNS سیستم", lang),
                    systemImage: "network.badge.shield.half.filled"
                )
                .font(.headline)
                Spacer()
                if appState.isApplyingDNS {
                    ProgressView().controlSize(.small)
                }
            }

            Text(
                L10n.t(
                    "Instantly switch macOS Wi-Fi DNS servers to prevent ISP DNS leaks or block ads/trackers.",
                    "تغییر فوری DNS مک برای جلوگیری از نشت DNS یا مسدودسازی تبلیغات و ردیاب‌ها.",
                    lang
                )
            )
            .font(.caption)
            .foregroundColor(.secondary)

            VStack(spacing: 6) {
                ForEach(DNSPreset.allCases) { preset in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.displayName)
                                .font(.subheadline.weight(.medium))
                            Text(preset == .dhcp ? L10n.t("System Default", "پیش‌فرض سیستم", lang) : preset.servers.joined(separator: ", "))
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(
                            appState.activeDNSPreset == preset
                                ? L10n.t("Active", "فعال", lang)
                                : L10n.t("Apply", "اعمال", lang)
                        ) {
                            Task { await appState.applyDNSPreset(preset) }
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(appState.activeDNSPreset == preset ? .green : .accentColor)
                        .disabled(appState.isApplyingDNS)
                    }
                    .padding(.vertical, 3)
                }
            }

            if let msg = appState.lastDNSMessage {
                Text(msg)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    // MARK: - 4. Trusted Wi-Fi Guard

    private func wifiGuardCard(lang: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    L10n.t("Trusted Wi-Fi Guard", "محافظت در وای‌فای‌های ناشناس", lang),
                    systemImage: "wifi.exclamationmark"
                )
                .font(.headline)
                Spacer()
                Button {
                    Task { await appState.refreshWiFiSSID() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
            }

            HStack {
                Text(L10n.t("Current Wi-Fi:", "وای‌فای فعلی:", lang))
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                if let ssid = appState.currentWiFiSSID {
                    Text(ssid)
                        .font(.system(.subheadline, design: .monospaced).bold())
                        .foregroundColor(appState.isCurrentWiFiTrusted ? .green : .orange)
                    Spacer()
                    if !appState.trustedWiFiSSIDs.contains(ssid) {
                        Button(L10n.t("Trust This Wi-Fi", "اعتماد به این شبکه", lang)) {
                            appState.trustCurrentWiFi()
                        }
                        .controlSize(.small)
                    }
                } else {
                    Text(L10n.t("Not connected / Ethernet", "متصل نیست / کابل شبکه", lang))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                }
            }

            Toggle(
                L10n.t("Alert when joining an untrusted Wi-Fi network", "هشدار هنگام اتصال به وای‌فای ناشناس", lang),
                isOn: $appState.untrustedWiFiGuardEnabled
            )
            .font(.caption)

            Toggle(
                L10n.t("Auto-Trigger Kill Switch on untrusted Wi-Fi if VPN is off", "فعال‌سازی خودکار Kill Switch روی وای‌فای ناشناس بدون VPN", lang),
                isOn: $appState.untrustedWiFiAutoKillSwitch
            )
            .font(.caption)
            .disabled(!appState.untrustedWiFiGuardEnabled)

            Divider()

            Text(L10n.t("Trusted Networks:", "شبکه‌های مورد اعتماد:", lang))
                .font(.caption.bold())
                .foregroundColor(.secondary)

            if appState.trustedWiFiSSIDs.isEmpty {
                Text(L10n.t("No trusted Wi-Fi networks saved yet.", "هنوز شبکه وای‌فای مورد اعتمادی ثبت نشده است.", lang))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else {
                ForEach(Array(appState.trustedWiFiSSIDs).sorted(), id: \.self) { ssid in
                    HStack {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundColor(.green)
                            .font(.caption2)
                        Text(ssid)
                            .font(.caption)
                        Spacer()
                        Button {
                            appState.removeTrustedWiFi(ssid)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption2)
                                .foregroundColor(.red.opacity(0.75))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    // MARK: - 5. App Auto-Quit on VPN Drop

    private func autoQuitAppsCard(lang: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    L10n.t("App Auto-Quit on VPN Drop", "بستن خودکار برنامه‌ها هنگام قطع VPN", lang),
                    systemImage: "xmark.app.fill"
                )
                .font(.headline)
                Spacer()
                Button(L10n.t("Quit Now", "بستن الان", lang)) {
                    appState.triggerAutoQuitAppsNow()
                }
                .controlSize(.small)
                .disabled(appState.autoQuitAppNames.isEmpty)
            }

            Toggle(
                L10n.t("Automatically quit listed apps when VPN disconnects", "بستن خودکار برنامه‌های لیست زیر هنگام قطع شدن VPN", lang),
                isOn: $appState.autoQuitAppsEnabled
            )
            .font(.caption)

            HStack(spacing: 8) {
                TextField(
                    L10n.t("App name (e.g. Brave Browser, Safari)", "نام برنامه (مثلاً Safari یا Brave Browser)", lang),
                    text: $vm.newAutoQuitApp
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    appState.addAutoQuitApp(vm.newAutoQuitApp)
                    vm.newAutoQuitApp = ""
                }
                Button(L10n.t("Add", "افزودن", lang)) {
                    appState.addAutoQuitApp(vm.newAutoQuitApp)
                    vm.newAutoQuitApp = ""
                }
                .controlSize(.small)
                .disabled(vm.newAutoQuitApp.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if appState.autoQuitAppNames.isEmpty {
                Text(L10n.t("No apps configured.", "برنامه‌ای اضافه نشده است.", lang))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else {
                ForEach(appState.autoQuitAppNames, id: \.self) { appName in
                    HStack {
                        Image(systemName: "app.badge")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(appName)
                            .font(.caption.weight(.medium))
                        Spacer()
                        Button {
                            appState.removeAutoQuitApp(appName)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption2)
                                .foregroundColor(.red.opacity(0.75))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    // MARK: - 6. Global Hotkey & Config Backup / Restore

    private func backupAndHotkeyCard(lang: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                L10n.t("Backup, Restore & Global Hotkey", "پشتیبان‌گیری، بازیابی و کلید میانبر", lang),
                systemImage: "externaldrive.badge.checkmark"
            )
            .font(.headline)

            HStack {
                Toggle(
                    L10n.t("Global Kill Switch Hotkey (⌘⇧K)", "کلید میانبر سراسری Kill Switch (⌘⇧K)", lang),
                    isOn: $appState.globalHotkeyEnabled
                )
                .font(.caption)
                Spacer()
                Text("⌘ ⇧ K")
                    .font(.system(.caption, design: .monospaced).bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.15)))
                    .foregroundColor(.accentColor)
            }

            Divider()

            Text(
                L10n.t(
                    "Export all firewall rules, blocklists, custom cities, Wi-Fi lists, and preferences to a JSON file, or restore them on any Mac.",
                    "خروجی گرفتن از تمام قوانین، IPهای مسدودشده، شهرهای دلخواه، شبکه‌های وای‌فای و تنظیمات در فایل JSON یا بازیابی آن‌ها.",
                    lang
                )
            )
            .font(.caption)
            .foregroundColor(.secondary)

            HStack(spacing: 12) {
                Button {
                    exportConfigFile(lang: lang)
                } label: {
                    Label(L10n.t("Export Config (JSON)", "خروجی تنظیمات (JSON)", lang), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    importConfigFile(lang: lang)
                } label: {
                    Label(L10n.t("Import Config (JSON)", "ورودی / بازیابی تنظیمات", lang), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
            }

            if let msg = vm.backupStatusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundColor(vm.backupIsError ? .red : .green)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func exportConfigFile(lang: AppLanguage) {
        guard let data = appState.exportConfigJSON() else {
            vm.backupIsError = true
            vm.backupStatusMessage = L10n.t("Failed to encode configuration.", "خطا در آماده‌سازی فایل پشتیبان.", lang)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "IPKillSwitch-Backup.json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                vm.backupIsError = false
                vm.backupStatusMessage = L10n.t("Saved backup to \(url.lastPathComponent).", "فایل پشتیبان در \(url.lastPathComponent) ذخیره شد.", lang)
            } catch {
                vm.backupIsError = true
                vm.backupStatusMessage = error.localizedDescription
            }
        }
    }

    private func importConfigFile(lang: AppLanguage) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                switch appState.importConfigJSON(data) {
                case .success(let msg):
                    vm.backupIsError = false
                    vm.backupStatusMessage = msg
                case .failure(let err):
                    vm.backupIsError = true
                    vm.backupStatusMessage = err.localizedDescription
                }
            } catch {
                vm.backupIsError = true
                vm.backupStatusMessage = error.localizedDescription
            }
        }
    }
}
