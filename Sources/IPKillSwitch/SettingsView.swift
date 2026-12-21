import SwiftUI

final class SettingsViewState: ObservableObject {
    @Published var newTrustedIP: String = ""
    @Published var newTrustedWiFi: String = ""
    @Published var showAppPicker: Bool = false
    @Published var runningApps: [KillTargetApp] = []
}

struct SettingsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var ui = SettingsViewState()

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // MARK: - Always-On & System Section
                sectionCard(
                    title: l10n.t("اجرای دائمی و سیستم (Always-On)", "Always-On & System"),
                    icon: "power.circle.fill",
                    color: .purple
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { coordinator.launchAtLoginEnabled },
                            set: { coordinator.setLaunchAtLogin($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("اجرای خودکار با روشن شدن مک + Keep-Alive", "Launch at Login & Auto-Restart"))
                                    .fontWeight(.medium)
                                Text(l10n.t("همیشه در پس‌زمینه فعال می‌ماند و در صورت بسته شدن غیرمنتظره دوباره اجرا می‌شود", "Starts automatically with macOS and restarts if crashed"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.autoArmOnLaunch) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("قفل خودکار IP هنگام شروع برنامه", "Auto-Arm on Launch"))
                                    .fontWeight(.medium)
                                Text(l10n.t("به محض باز شدن برنامه، IP و Wi-Fi فعلی را قفل و محافظت را فعال می‌کند", "Automatically locks onto current IP/Wi-Fi at startup"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.hideDockWhenClosed) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("مخفی کردن از Dock پس از بستن پنجره", "Hide from Dock When Window Closed"))
                                    .fontWeight(.medium)
                                Text(l10n.t("برنامه فقط در منو بار بالا فعال می‌ماند و Dock را شلوغ نمی‌کند", "Keeps running quietly in the Menu Bar without cluttering Dock"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        HStack {
                            Text(l10n.t("نسخه برنامه:", "App Version:"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("IP Kill Switch \(AppInfo.fullVersion)")
                                .font(.caption.monospaced().weight(.semibold))
                                .environment(\.layoutDirection, .leftToRight)
                            Spacer()
                        }
                    }
                }

                // MARK: - Triggers Section
                sectionCard(
                    title: l10n.t("شرط‌های فعال شدن کیل سوییچ (Triggers)", "Kill Switch Triggers"),
                    icon: "bolt.shield.fill",
                    color: .blue
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $coordinator.settings.triggerOnPublicIPChange) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("تغییر IP عمومی (Public IP)", "Public IP Change"))
                                    .fontWeight(.medium)
                                Text(l10n.t("مثلاً قطع شدن VPN یا عوض شدن اینترنت خروجی شرکت", "Triggers when external IP changes or VPN leaks"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        if coordinator.settings.triggerOnPublicIPChange {
                            HStack {
                                Text(l10n.t("فاصله بررسی IP عمومی:", "Public IP check interval:"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Picker("", selection: $coordinator.settings.checkIntervalSeconds) {
                                    Text("2s").tag(2.0)
                                    Text("3s").tag(3.0)
                                    Text("5s").tag(5.0)
                                    Text("10s").tag(10.0)
                                    Text("30s").tag(30.0)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 240)
                            }
                            .padding(.leading, 22)
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.triggerOnLocalIPChange) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("تغییر IP داخلی یا اینترفیس شبکه (آنی)", "Local IP / Interface Change (Instant)"))
                                    .fontWeight(.medium)
                                Text(l10n.t("تشخیص لحظه‌ای در حد میلی‌ثانیه بدون نیاز به اینترنت", "Instant millisecond detection via macOS Network Monitor"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.triggerOnWiFiChange) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("تغییر شبکه Wi-Fi (آنی)", "Wi-Fi Network Change (Instant)"))
                                    .fontWeight(.medium)
                                Text(l10n.t("به محض جابه‌جایی بین Wi-Fiهای شرکت عمل می‌کند", "Triggers immediately when switching between Wi-Fi SSIDs"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.triggerOnVPNDrop) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("قطع شدن تونل VPN (utun)", "VPN Tunnel Drop (utun)"))
                                    .fontWeight(.medium)
                                Text(l10n.t("اگر هنگام قفل کردن VPN وصل بود و قطع شد، فوراً عمل می‌کند", "Triggers if an active VPN interface disappears"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                // MARK: - Actions Section
                sectionCard(
                    title: l10n.t("اقدامات هنگام فعال شدن (Kill Actions)", "Kill Switch Actions"),
                    icon: "flame.fill",
                    color: .red
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $coordinator.settings.actionBlockFirewall) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("مسدودسازی کامل اینترنت با فایروال مک (pf)", "Block All Internet via macOS pf Firewall"))
                                    .fontWeight(.medium)
                                Text(l10n.t("قطع ترافیک در سطح کرنل تا زمانی که دکمه بازگردانی را بزنید", "Kernel-level packet drop until you manually restore"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        if coordinator.settings.actionBlockFirewall {
                            VStack(alignment: .leading, spacing: 8) {
                                Toggle(
                                    l10n.t("اجازه دسترسی به شبکه داخلی شرکت (LAN: 192.168 / 10.x)", "Allow Local LAN Traffic (192.168 / 10.x)"),
                                    isOn: $coordinator.settings.allowLANInFirewall
                                )
                                .font(.caption)

                                HStack(spacing: 10) {
                                    Image(systemName: coordinator.isPasswordlessFirewallReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .foregroundColor(coordinator.isPasswordlessFirewallReady ? .green : .orange)
                                    Text(
                                        coordinator.isPasswordlessFirewallReady
                                        ? l10n.t("فایروال آنی بدون رمز فعال است (اجرا در کمتر از ۲۰ میلی‌ثانیه)", "Instant passwordless firewall ready (<20ms)")
                                        : l10n.t("برای قطع آنی بدون پنجره رمز، یک‌بار دسترسی فایروال بدهید", "Authorize pfctl once for instant zero-prompt blocking")
                                    )
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                    Spacer()

                                    if coordinator.isPasswordlessFirewallReady {
                                        Button(l10n.t("حذف دسترسی", "Revoke")) {
                                            coordinator.removePasswordlessFirewall()
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    } else {
                                        Button(l10n.t("فعال‌سازی آنی", "Enable Instant")) {
                                            coordinator.setupPasswordlessFirewall()
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    }
                                }
                                .padding(8)
                                .background(Color(nsColor: .windowBackgroundColor))
                                .cornerRadius(8)
                            }
                            .padding(.leading, 22)
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.actionTurnOffWiFi) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("خاموش کردن فوری Wi-Fi", "Turn Off Wi-Fi Immediately"))
                                    .fontWeight(.medium)
                                Text(l10n.t("بدون نیاز به رمز ادمین، کارت Wi-Fi مک را فوراً خاموش می‌کند", "Instantly disables Wi-Fi power without admin prompt"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.actionKillApps) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("بستن اجباری برنامه‌های انتخابی (Force Quit)", "Force-Quit Selected Apps"))
                                    .fontWeight(.medium)
                                Text(l10n.t("برنامه‌های حساس (مثل مرورگر، تلگرام، اسلک) را فوراً می‌بندد", "Immediately terminates selected apps on trigger"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        if coordinator.settings.actionKillApps {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(l10n.t("برنامه‌های هدف:", "Target apps:"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Button {
                                        ui.runningApps = coordinator.runningUserApps()
                                        ui.showAppPicker = true
                                    } label: {
                                        Label(l10n.t("انتخاب از برنامه‌های باز", "Pick Running App"), systemImage: "plus.app")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                if coordinator.settings.targetApps.isEmpty {
                                    Text(l10n.t("هیچ برنامه‌ای انتخاب نشده است.", "No target apps selected."))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                } else {
                                    FlowChipList(items: coordinator.settings.targetApps) { app in
                                        HStack(spacing: 4) {
                                            Text(app.name)
                                                .font(.caption)
                                            Button {
                                                coordinator.removeTargetApp(app)
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption2)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.red.opacity(0.14))
                                        .foregroundColor(.red)
                                        .cornerRadius(6)
                                    }
                                }
                            }
                            .padding(.leading, 22)
                        }

                        Divider()

                        Toggle(
                            l10n.t("پخش صدای هشدار و نوتیفیکیشن مک", "Alert Sound & macOS Notification"),
                            isOn: $coordinator.settings.actionSoundAndNotification
                        )
                    }
                }

                // MARK: - Trusted Whitelist Section
                sectionCard(
                    title: l10n.t("لیست مجاز (IP و Wi-Fiهای مطمئن)", "Trusted Whitelist (IPs & Wi-Fi)"),
                    icon: "checkmark.seal.fill",
                    color: .green
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        // Trusted IPs
                        VStack(alignment: .leading, spacing: 6) {
                            Text(l10n.t("IPهای عمومی مجاز (با تغییر به این‌ها کیل سوییچ فعال نمی‌شود)", "Trusted Public IPs"))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)

                            HStack {
                                TextField("e.g. 185.x.x.x", text: $ui.newTrustedIP)
                                    .textFieldStyle(.roundedBorder)
                                    .environment(\.layoutDirection, .leftToRight)
                                Button(l10n.t("افزودن", "Add")) {
                                    coordinator.addTrustedIP(ui.newTrustedIP)
                                    ui.newTrustedIP = ""
                                }
                                .buttonStyle(.bordered)
                                Button(l10n.t("افزودن IP فعلی", "Add Current")) {
                                    coordinator.addTrustedIP(coordinator.snapshot.publicIP)
                                }
                                .buttonStyle(.bordered)
                                .disabled(coordinator.snapshot.publicIP == "—")
                            }

                            if !coordinator.settings.trustedPublicIPs.isEmpty {
                                FlowChipList(items: coordinator.settings.trustedPublicIPs) { ip in
                                    HStack(spacing: 4) {
                                        Text(ip)
                                            .font(.caption.monospaced())
                                            .environment(\.layoutDirection, .leftToRight)
                                        Button {
                                            coordinator.removeTrustedIP(ip)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption2)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.green.opacity(0.14))
                                    .foregroundColor(.green)
                                    .cornerRadius(6)
                                }
                            }
                        }

                        Divider()

                        // Trusted Wi-Fi
                        VStack(alignment: .leading, spacing: 6) {
                            Text(l10n.t("شبکه‌های Wi-Fi مجاز", "Trusted Wi-Fi Networks (SSIDs)"))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)

                            HStack {
                                TextField("Office-WiFi-5G", text: $ui.newTrustedWiFi)
                                    .textFieldStyle(.roundedBorder)
                                Button(l10n.t("افزودن", "Add")) {
                                    coordinator.addTrustedWiFi(ui.newTrustedWiFi)
                                    ui.newTrustedWiFi = ""
                                }
                                .buttonStyle(.bordered)
                                Button(l10n.t("افزودن Wi-Fi فعلی", "Add Current")) {
                                    coordinator.addTrustedWiFi(coordinator.snapshot.wifiSSID)
                                }
                                .buttonStyle(.bordered)
                                .disabled(coordinator.snapshot.wifiSSID == "—")
                            }

                            if !coordinator.settings.trustedWiFiSSIDs.isEmpty {
                                FlowChipList(items: coordinator.settings.trustedWiFiSSIDs) { ssid in
                                    HStack(spacing: 4) {
                                        Image(systemName: "wifi")
                                            .font(.caption2)
                                        Text(ssid)
                                            .font(.caption)
                                        Button {
                                            coordinator.removeTrustedWiFi(ssid)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption2)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.teal.opacity(0.14))
                                    .foregroundColor(.teal)
                                    .cornerRadius(6)
                                }
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
        .sheet(isPresented: $ui.showAppPicker) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(l10n.t("انتخاب برنامه برای Force Quit", "Select Running Apps to Force-Quit"))
                        .font(.headline)
                    Spacer()
                    Button(l10n.t("بستن", "Done")) {
                        ui.showAppPicker = false
                    }
                    .buttonStyle(.borderedProminent)
                }

                List(ui.runningApps) { app in
                    let isSelected = coordinator.settings.targetApps.contains(where: { $0.bundleIdentifier == app.bundleIdentifier })
                    HStack {
                        VStack(alignment: .leading) {
                            Text(app.name)
                                .fontWeight(.medium)
                            Text(app.bundleIdentifier)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(isSelected ? l10n.t("حذف", "Remove") : l10n.t("افزودن", "Add")) {
                            if isSelected {
                                coordinator.removeTargetApp(app)
                            } else {
                                coordinator.addTargetApp(app)
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(isSelected ? .red : .blue)
                    }
                }
            }
            .padding(16)
            .frame(width: 440, height: 380)
            .environment(\.layoutDirection, coordinator.settings.language.isRTL ? .rightToLeft : .leftToRight)
        }
    }

    @ViewBuilder
    private func sectionCard<Content: View>(title: String, icon: String, color: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundColor(color)
                Text(title)
                    .font(.headline)
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(12)
    }
}

struct FlowChipList<Data: RandomAccessCollection, Content: View>: View where Data.Element: Hashable {
    let items: Data
    let content: (Data.Element) -> Content

    var body: some View {
        // Simple wrapping horizontal stack using LazyVGrid adaptive columns
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(Array(items), id: \.self) { item in
                content(item)
            }
        }
    }
}
