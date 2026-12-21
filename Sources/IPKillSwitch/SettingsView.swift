import SwiftUI
import IPKillSwitchCore

final class SettingsViewState: ObservableObject {
    @Published var newTrustedIP: String = ""
    @Published var newTrustedWiFi: String = ""
    @Published var showAppPicker: Bool = false
    @Published var runningApps: [KillTargetApp] = []
    @Published var newVPNEndpoint: String = ""
    @Published var isDetecting: Bool = false
}

struct SettingsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var ui = SettingsViewState()

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // MARK: - Protection Mode & Firewall Helper
                sectionCard(
                    title: l10n.t("حالت محافظت و ابزار فایروال", "Protection Mode & Firewall Helper"),
                    icon: "lock.shield.fill",
                    color: .green
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker(l10n.t("حالت محافظت:", "Protection mode:"), selection: $coordinator.settings.protectionMode) {
                            ForEach(ProtectionMode.allCases) { mode in
                                Text(mode.title(lang: coordinator.settings.language)).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        Text(
                            coordinator.settings.protectionMode == .vpnLock
                            ? l10n.t(
                                "از لحظه فعال‌سازی، فایروال فقط ترافیک داخل تونل VPN و اتصال به سرور VPN را عبور می‌دهد. اگر VPN قطع شود، هیچ بسته‌ای (IPv4، IPv6 یا DNS) خارج نمی‌شود. نیاز به VPN وصل و ابزار فایروال دارد.",
                                "From the moment you arm, the firewall only passes traffic inside the VPN tunnel and to the VPN server. If the VPN drops, no packet (IPv4, IPv6 or DNS) can leave. Requires a connected VPN and the firewall helper.")
                            : l10n.t(
                                "ترافیک عادی جریان دارد و با تشخیص تغییر، کیل سوییچ اجرا می‌شود. بین تغییر و تشخیص چند ثانیه فاصله هست؛ برای صفر نشت از «قفل VPN» استفاده کنید.",
                                "Traffic flows normally and the kill switch fires when a change is detected. There is a detection window of a few seconds; use VPN Lock for zero leaks.")
                        )
                        .font(.caption)
                        .foregroundColor(.secondary)

                        if coordinator.protectionState == .armed,
                           let active = coordinator.activeMode, active != coordinator.settings.protectionMode {
                            Text(l10n.t("تغییر حالت پس از فعال‌سازی مجدد اعمال می‌شود.", "The new mode applies the next time you arm."))
                                .font(.caption2)
                                .foregroundColor(.orange)
                        }

                        Divider()

                        HStack(spacing: 10) {
                            Image(systemName: coordinator.isHelperReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundColor(coordinator.isHelperReady ? .green : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(helperTitle)
                                    .font(.caption.weight(.semibold))
                                Text(l10n.t(
                                    "یک اسکریپت کوچک متعلق به root که فقط قوانین pf این برنامه را اعمال می‌کند. تمام ورودی‌ها اعتبارسنجی می‌شوند.",
                                    "A small root-owned script that only applies this app's pf rules. Every input is validated."
                                ))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            }
                            Spacer()
                            if coordinator.isHelperReady {
                                Button(l10n.t("حذف", "Uninstall")) {
                                    coordinator.uninstallHelper()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(coordinator.isBusy || coordinator.protectionState != .disarmed)
                            } else {
                                Button(coordinator.helperNeedsReinstall ? l10n.t("نصب مجدد", "Reinstall") : l10n.t("نصب", "Install")) {
                                    coordinator.installHelper()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(coordinator.isBusy)
                            }
                        }
                        .padding(8)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .cornerRadius(8)

                        Toggle(isOn: $coordinator.settings.allowLANInFirewall) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("اجازه دسترسی به شبکه داخلی (LAN)", "Allow Local Network (LAN)"))
                                    .fontWeight(.medium)
                                Text(l10n.t(
                                    "پرینتر، NAS و دستگاه‌های 192.168/10.x در دسترس می‌مانند. DNS به روتر همیشه مسدود است تا نشت DNS رخ ندهد.",
                                    "Printers, NAS and 192.168/10.x devices stay reachable. DNS to the router is always blocked to prevent DNS leaks."
                                ))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            }
                        }

                        Toggle(isOn: $coordinator.settings.persistLockAcrossReboot) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("حفظ قفل فایروال پس از ری‌استارت", "Keep Firewall Lock Across Reboot"))
                                    .fontWeight(.medium)
                                Text(l10n.t(
                                    "قفل در زمان بوت، قبل از ورود کاربر و اجرای برنامه، دوباره اعمال می‌شود.",
                                    "The lock is re-applied at boot, before login and before the app starts."
                                ))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                // MARK: - VPN Lock Section
                sectionCard(
                    title: l10n.t("قفل VPN: سرورهای مجاز", "VPN Lock: Allowed VPN Servers"),
                    icon: "server.rack",
                    color: .indigo
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $coordinator.settings.autoDetectVPNEndpoints) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("تشخیص خودکار سرور VPN از macOS", "Auto-detect VPN server from macOS"))
                                    .fontWeight(.medium)
                                Text(l10n.t(
                                    "آدرس سروری که macOS برای VPN فعال گزارش می‌کند (ServerAddress) مجاز می‌شود.",
                                    "Allows the server address macOS reports for the active VPN (ServerAddress)."
                                ))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            }
                        }

                        HStack(spacing: 6) {
                            Text(l10n.t("سرور فعلی:", "Detected now:"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(coordinator.snapshot.vpnServerAddresses.isEmpty ? "—" : coordinator.snapshot.vpnServerAddresses.joined(separator: ", "))
                                .font(.caption.monospaced())
                                .environment(\.layoutDirection, .leftToRight)
                            Spacer()
                        }

                        HStack {
                            TextField(l10n.t("IP سرور VPN، مثلاً 185.x.x.x", "VPN server IP, e.g. 185.x.x.x"), text: $ui.newVPNEndpoint)
                                .textFieldStyle(.roundedBorder)
                                .environment(\.layoutDirection, .leftToRight)
                            Button(l10n.t("افزودن", "Add")) {
                                coordinator.addVPNEndpoint(ui.newVPNEndpoint)
                                ui.newVPNEndpoint = ""
                            }
                            .buttonStyle(.bordered)
                            Button {
                                ui.isDetecting = true
                                Task {
                                    await coordinator.detectEndpointCandidates()
                                    ui.isDetecting = false
                                }
                            } label: {
                                Label(l10n.t("پیدا کردن", "Find"), systemImage: "magnifyingglass")
                            }
                            .buttonStyle(.bordered)
                            .disabled(ui.isDetecting)
                        }

                        if !coordinator.settings.vpnEndpoints.isEmpty {
                            FlowChipList(items: coordinator.settings.vpnEndpoints) { ip in
                                HStack(spacing: 4) {
                                    Text(ip)
                                        .font(.caption.monospaced())
                                        .environment(\.layoutDirection, .leftToRight)
                                    Button {
                                        coordinator.removeVPNEndpoint(ip)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.indigo.opacity(0.14))
                                .foregroundColor(.indigo)
                                .cornerRadius(6)
                            }
                        }

                        if !coordinator.endpointCandidates.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(l10n.t(
                                    "اتصال‌های بیرون از تونل (فقط سرور VPN خودتان را اضافه کنید):",
                                    "Connections outside the tunnel (only add your own VPN server):"
                                ))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                                ForEach(coordinator.endpointCandidates, id: \.self) { c in
                                    HStack(spacing: 8) {
                                        Image(systemName: c.looksLikeVPN ? "checkmark.shield" : "questionmark.circle")
                                            .foregroundColor(c.looksLikeVPN ? .green : .secondary)
                                        Text("\(c.address):\(c.port)")
                                            .font(.caption.monospaced())
                                            .environment(\.layoutDirection, .leftToRight)
                                        Text(c.processName)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                        Spacer()
                                        Button(l10n.t("افزودن", "Add")) {
                                            coordinator.addVPNEndpoint(c.address)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(coordinator.settings.vpnEndpoints.contains(c.address))
                                    }
                                }
                            }
                            .padding(8)
                            .background(Color(nsColor: .windowBackgroundColor))
                            .cornerRadius(8)
                        }
                    }
                }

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

                                HStack(spacing: 10) {
                                    Image(systemName: coordinator.isHelperReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .foregroundColor(coordinator.isHelperReady ? .green : .orange)
                                    Text(
                                        coordinator.isHelperReady
                                        ? l10n.t("ابزار فایروال نصب است: مسدودسازی آنی بدون پنجره رمز", "Firewall helper installed: instant blocking without a password prompt")
                                        : l10n.t("بدون ابزار فایروال، هنگام اجرا پنجره رمز ادمین باز می‌شود و تا وارد کردن رمز ترافیک قطع نیست. بخش «حالت محافظت» را ببینید.", "Without the firewall helper an admin prompt appears and traffic is not blocked until you enter the password. See Protection Mode above.")
                                    )
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    Spacer()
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

                        Divider()

                        Toggle(isOn: $coordinator.settings.fetchGeoInfo) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("نمایش ISP و موقعیت IP", "Show ISP & Location of IP"))
                                    .fontWeight(.medium)
                                Text(l10n.t("IP عمومی برای ipwho.is ارسال می‌شود. برای حریم خصوصی بیشتر خاموش کنید.", "Sends your public IP to ipwho.is. Turn off for more privacy."))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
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
                                TextField("185.x.x.x  /  185.1.2.0/24", text: $ui.newTrustedIP)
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
                                    if let ssid = coordinator.snapshot.wifiSSID {
                                        coordinator.addTrustedWiFi(ssid)
                                    }
                                }
                                .buttonStyle(.bordered)
                                .disabled(coordinator.snapshot.wifiSSID == nil)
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

    private var helperTitle: String {
        if coordinator.isHelperReady {
            return l10n.t("ابزار فایروال نصب و آماده است", "Firewall helper installed and ready")
        }
        if coordinator.helperNeedsReinstall {
            return l10n.t("ابزار فایروال قدیمی یا ناقص است؛ دوباره نصب کنید", "Firewall helper is outdated or incomplete; reinstall it")
        }
        return l10n.t("ابزار فایروال نصب نیست", "Firewall helper not installed")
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
