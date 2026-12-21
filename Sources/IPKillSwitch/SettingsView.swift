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
        Group {
        if coordinator.settings.requireTouchIDToUnlock && !coordinator.isSettingsUnlocked {
            VStack(spacing: 16) {
                Spacer()
                Image(systemName: "touchid")
                    .font(.system(size: 54))
                    .foregroundColor(.blue)
                Text(l10n.t("تنظیمات با Touch ID قفل شده است", "Settings Locked with Touch ID"))
                    .font(.title2.bold())
                Text(l10n.t("برای تغییر تنظیمات امنیتی یا غیرفعال کردن قفل، احراز هویت کنید.", "Authenticate with Touch ID or your Mac password to modify settings."))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                Button {
                    coordinator.unlockSettingsWithTouchID()
                } label: {
                    Label(l10n.t("باز کردن با Touch ID", "Unlock with Touch ID"), systemImage: "touchid")
                        .font(.headline)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        } else {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if coordinator.settings.requireTouchIDToUnlock {
                    HStack {
                        Image(systemName: "lock.open.fill")
                            .foregroundColor(.green)
                        Text(l10n.t("تنظیمات با Touch ID باز شده است", "Settings unlocked via Touch ID"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Button {
                            coordinator.lockSettings()
                        } label: {
                            Label(l10n.t("قفل مجدد", "Lock Now"), systemImage: "lock.fill")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.green.opacity(0.10))
                    .cornerRadius(10)
                }

                // MARK: - Security Hardening (Zero-Leak & Touch ID)
                sectionCard(
                    title: l10n.t("امنیت پیشرفته (Zero-Leak & Touch ID)", "Security Hardening (Zero-Leak & Touch ID)"),
                    icon: "lock.shield.fill",
                    color: .indigo
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $coordinator.settings.strictVPNOnlyMode) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("حالت سخت‌گیرانه VPN-Only در فایروال pf (Zero-Leak واقعی)", "Strict VPN-Only Mode in pf Firewall (Zero-Leak)"))
                                    .fontWeight(.medium)
                                Text(l10n.t("از لحظه قفل کردن، فقط تونل VPN و خود سرور VPN باز است؛ DNS بیرون از تونل هم بسته می‌شود. اگر VPN قطع شود هیچ بسته‌ای با IP واقعی خارج نمی‌شود", "From arming on, only the VPN tunnel and the VPN server are reachable and DNS outside the tunnel is dropped. If the VPN drops, no packet leaves with your real IP"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        if coordinator.settings.strictVPNOnlyMode {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(l10n.t("IP سرور VPN (اختیاری، اگر خودکار پیدا نشد)", "VPN server IPs (optional, if not detected automatically)"))
                                    .font(.caption)
                                TextField("203.0.113.10, 2001:db8::1", text: Binding(
                                    get: { coordinator.settings.strictVPNServerIPs.joined(separator: ", ") },
                                    set: { coordinator.settings.strictVPNServerIPs = $0.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init) }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.caption, design: .monospaced))
                                Text(l10n.t("سرور به‌صورت خودکار از تنظیمات VPN مک (ServerAddress) و مسیرهای میزبان خوانده می‌شود", "Detected automatically from the macOS VPN service (ServerAddress) and host routes"))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.leading, 20)
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.persistLockAcrossReboot) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("حفظ قفل فایروال بعد از ری‌استارت", "Keep the firewall lock across restarts"))
                                    .fontWeight(.medium)
                                Text(l10n.t("قفل پیش از ورود کاربر و پیش از اجرای برنامه دوباره اعمال می‌شود (نیاز به helper)", "Re-applied at boot, before login and before the app starts (needs the helper)"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.blockIPv6InFirewall) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("مسدودسازی کامل IPv6 (جلوگیری از IPv6 Leak)", "Block All IPv6 Traffic (Prevent IPv6 Leak)"))
                                    .fontWeight(.medium)
                                Text(l10n.t("جلوی نشت IPv6 واقعی سیستم روی شبکه‌های Wi-Fi شرکت را می‌گیرد", "Drops all non-loopback IPv6 packets in pf firewall"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.panicHotkeyEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("کلید میانبر اضطراری سراسری (⌘⇧K)", "Global Panic Hotkey (⌘⇧K)"))
                                    .fontWeight(.medium)
                                Text(l10n.t("با فشردن ⌘⇧K از هر جای سیستم، کیل‌سوییچ فوراً فعال یا اینترنت بازیابی می‌شود", "Press ⌘⇧K from anywhere on macOS to immediately trigger Kill Switch or restore network"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.flushStatesAndDNS) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("قطع فوری کانکشن‌های باز قبلی (pfctl -F states) + پاک‌سازی کش DNS", "Flush Open Connections (pfctl -F states) & DNS Cache"))
                                    .fontWeight(.medium)
                                Text(l10n.t("تمام سوکت‌های TCP/UDP باز قبلی و کش DNS مک درجا پاک می‌شوند", "Immediately kills pre-existing sockets and flushes macOS DNS cache"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.requireTouchIDToUnlock) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("قفل بازگردانی اینترنت و تنظیمات با Touch ID / رمز مک", "Require Touch ID / Mac Password to Unlock & Edit"))
                                    .fontWeight(.medium)
                                Text(l10n.t("برای غیرفعال کردن کیل سوییچ، وصل مجدد اینترنت یا تغییر تنظیمات احراز هویت می‌خواهد", "Prevents accidental or unauthorized disarming, restore, or settings edits"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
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

                        Toggle(isOn: $coordinator.settings.showDesktopWidget) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("نمایش ویجت زنده روی دسکتاپ", "Show Live Desktop Widget"))
                                    .fontWeight(.medium)
                                Text(l10n.t("ویجت شیشه‌ای قابل جابه‌جایی با نمایش لحظه‌ای IP، پرچم، DNS و دکمه قفل", "Draggable frosted-glass Desktop widget with live IP, flag, DNS & arm button"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        if coordinator.settings.showDesktopWidget {
                            HStack {
                                Text(l10n.t("حالت قرارگیری ویجت:", "Widget placement:"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Picker("", selection: $coordinator.settings.widgetLayerMode) {
                                    ForEach(WidgetLayerMode.allCases) { mode in
                                        Text(mode.title(lang: coordinator.settings.language)).tag(mode)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 240)
                            }
                            .padding(.leading, 22)
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("نمایش کنار آیکون منو بار", "Menu Bar Live Display"))
                                    .fontWeight(.medium)
                                Text(l10n.t("بدون کلیک کردن، همیشه پرچم کشور و IP را بالای صفحه ببینید", "Always show country flag and/or Public IP in the top menu bar"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Picker("", selection: $coordinator.settings.menuBarDisplayStyle) {
                                ForEach(MenuBarDisplayStyle.allCases) { style in
                                    Text(style.title(lang: coordinator.settings.language)).tag(style)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 290)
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

                        Toggle(isOn: $coordinator.settings.triggerOnGatewayChange) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("تغییر روتر / Gateway (آنی)", "Gateway / Router Change (Instant)"))
                                    .fontWeight(.medium)
                                Text(l10n.t("حتی اگر IP تغییر نکند ولی روتر شبکه داخلی عوض شود عمل می‌کند", "Triggers if the default router/gateway changes"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: $coordinator.settings.triggerOnDNSChange) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("تشخیص نشت یا تغییر DNS (آنی)", "DNS Leak / Change Detection (Instant)"))
                                    .fontWeight(.medium)
                                Text(l10n.t("اگر سرورهای DNS سیستم تغییر کنند یا نشت DNS رخ دهد عمل می‌کند", "Triggers if system DNS servers change or leak"))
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

                        Divider()

                        Toggle(isOn: $coordinator.settings.triggerOnSystemProxyChange) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("تغییر یا قطع پروکسی سیستم (SOCKS5 / HTTP)", "System Proxy Change / Drop (SOCKS5 / HTTP)"))
                                    .fontWeight(.medium)
                                Text(l10n.t("مناسب V2Ray / Clash / Sing-box بدون TUN — تغییر پورت یا خاموش شدن پروکسی مک را تشخیص می‌دهد", "For non-TUN V2Ray/Clash/Sing-box — triggers if macOS system proxy drops or changes port"))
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
                                        ? l10n.t("helper فایروال نصب است: قطع آنی بدون پنجره رمز، تشخیص دستکاری و حفظ قفل بعد از ری‌استارت", "Firewall helper installed: instant blocking without a prompt, tamper detection, lock kept across restarts")
                                        : (FirewallController.shared.isHelperInstalled
                                           ? l10n.t("helper قدیمی است؛ یک‌بار دوباره نصب کنید", "The firewall helper is outdated; install it again")
                                           : l10n.t("یک‌بار helper فایروال را نصب کنید (فقط همان یک فایل اجازه‌ی اجرا بدون رمز می‌گیرد، نه pfctl)", "Install the firewall helper once (only that one file may run without a password, not pfctl)"))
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

                        Divider()

                        Toggle(isOn: $coordinator.settings.smartAutoRestore) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("بازگردانی خودکار هوشمند (Smart Auto-Restore)", "Smart Auto-Restore"))
                                    .fontWeight(.medium)
                                Text(l10n.t("وقتی پس از قطع شدن، دوباره VPN یا پروکسی امن وصل شد، فایروال را خودکار باز و محافظت را دوباره فعال می‌کند", "Automatically restores firewall & re-arms protection when VPN/Proxy or trusted IP returns"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Toggle(isOn: $coordinator.settings.relaunchKilledAppsOnRestore) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("اجرای مجدد برنامه‌های بسته‌شده هنگام بازگردانی دستی", "Relaunch Force-Quit Apps on Manual Restore"))
                                    .fontWeight(.medium)
                                Text(l10n.t("به‌صورت پیش‌فرض غیرفعال است — پس از وصل شدن دوباره اینترنت هیچ برنامه‌ای به‌صورت خودکار باز نمی‌شود", "Disabled by default — killed apps never reopen automatically when internet reconnects"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                // MARK: - Monitor-Only Alerts Section
                sectionCard(
                    title: l10n.t("حالت فقط هشدار (Monitor-Only Alerts)", "Monitor-Only IP Change Alerts"),
                    icon: "bell.badge.fill",
                    color: .orange
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $coordinator.settings.monitorOnlyIPAlerts) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("هشدار بصری و نوتیفیکیشن هنگام تغییر IP یا کشور (حتی در حالت غیرمسلح)", "Visual Banner & Notification on IP/Country Change (even when Disarmed)"))
                                    .fontWeight(.medium)
                                Text(l10n.t("بدون قطع کردن اینترنت، هر زمان IP یا کشور تغییر کرد یک بنر واضح در بالای برنامه و نوتیفیکیشن نمایش می‌دهد", "Shows a prominent banner and macOS notification whenever your IP or country changes without cutting internet"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        if coordinator.settings.monitorOnlyIPAlerts {
                            Toggle(
                                l10n.t("پخش صدای هشدار هنگام تغییر IP / کشور", "Play Alert Sound on IP / Country Change"),
                                isOn: $coordinator.settings.monitorOnlyPlaySound
                            )
                            .font(.caption)
                            .padding(.leading, 22)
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
                // MARK: - Persistence & Backup Section
                sectionCard(
                    title: l10n.t("ذخیره‌سازی دائمی و بکاپ (حفظ در آپدیت‌ها)", "Persistent Storage & Backup"),
                    icon: "externaldrive.fill.badge.checkmark",
                    color: .teal
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(l10n.t(
                            "تمام تنظیمات، لیست‌های مجاز و آرشیو IP خارج از فایل برنامه ذخیره می‌شوند؛ بنابراین در آپدیت‌های بعدی هیچ اطلاعاتی پاک نمی‌شود.",
                            "All settings, whitelists, and IP archives are stored outside the app bundle, so future updates preserve everything automatically."
                        ))
                        .font(.caption)
                        .foregroundColor(.secondary)

                        HStack(spacing: 8) {
                            Text(coordinator.dataFolderPath)
                                .font(.caption2.monospaced())
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .environment(\.layoutDirection, .leftToRight)
                            Spacer()
                            Button {
                                coordinator.openDataFolderInFinder()
                            } label: {
                                Label(l10n.t("نمایش در Finder", "Open Folder"), systemImage: "folder")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        HStack(spacing: 10) {
                            Button {
                                coordinator.exportSettingsBackup()
                            } label: {
                                Label(l10n.t("بکاپ تنظیمات (Export)", "Export Settings Backup"), systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)

                            Button {
                                coordinator.importSettingsBackup()
                            } label: {
                                Label(l10n.t("بازیابی تنظیمات (Import)", "Import Settings Backup"), systemImage: "square.and.arrow.down")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                // MARK: - GitHub Releases Update Checker Section
                sectionCard(
                    title: l10n.t("بروزرسانی برنامه (GitHub Releases)", "App Updates (GitHub Releases)"),
                    icon: "arrow.triangle.2.circlepath.circle.fill",
                    color: .blue
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(l10n.t("نسخه فعلی نصب‌شده:", "Installed Version:"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(AppInfo.fullVersion)
                                .font(.caption.monospaced().weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.15))
                                .cornerRadius(5)
                                .environment(\.layoutDirection, .leftToRight)
                            Spacer()
                            Button {
                                coordinator.checkForUpdates(userInitiated: true)
                            } label: {
                                if case .checking = coordinator.updateState {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.small)
                                        Text(l10n.t("در حال بررسی...", "Checking..."))
                                    }
                                } else {
                                    Label(l10n.t("بررسی نسخه جدید", "Check for Updates"), systemImage: "arrow.clockwise")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(coordinator.updateState == .checking)
                        }

                        Toggle(
                            l10n.t("بررسی خودکار نسخه جدید هنگام اجرای برنامه", "Check for updates automatically on launch"),
                            isOn: $coordinator.settings.autoCheckUpdatesOnLaunch
                        )
                        .font(.caption)

                        switch coordinator.updateState {
                        case .idle:
                            EmptyView()
                        case .checking:
                            EmptyView()
                        case .upToDate(let checkedAt):
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.green)
                                Text(l10n.t("برنامه به‌روز است (آخرین بررسی: ", "You are up to date (last checked: "))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                + Text(checkedAt, style: .time)
                                    .font(.caption.monospaced())
                                    .foregroundColor(.secondary)
                                + Text(")")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        case .updateAvailable(let info):
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Image(systemName: "sparkles")
                                        .foregroundColor(.green)
                                    Text(l10n.t("نسخه جدید منتشر شده است: v\(info.version)", "New version available: v\(info.version)"))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.green)
                                    Spacer()
                                }
                                if !info.notes.isEmpty {
                                    Text(info.notes)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(4)
                                }
                                HStack(spacing: 8) {
                                    if info.downloadURL != nil {
                                        Button {
                                            coordinator.installLatestRelease()
                                        } label: {
                                            Label(l10n.t("نصب خودکار و ری‌لانچ", "Auto-Install & Relaunch"), systemImage: "arrow.down.app.fill")
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.green)
                                        .controlSize(.small)
                                    }

                                    Button {
                                        coordinator.downloadLatestRelease()
                                    } label: {
                                        Label(l10n.t("دانلود دستی", "Download"), systemImage: "arrow.down.circle")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    Button {
                                        coordinator.openReleasePage()
                                    } label: {
                                        Label(l10n.t("صفحه GitHub", "View on GitHub"), systemImage: "safari")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(10)
                            .background(Color.green.opacity(0.10))
                            .cornerRadius(8)
                        case .downloading(let progress):
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(l10n.t("در حال دانلود نسخه جدید...", "Downloading update..."))
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Text("\(Int(progress * 100))%")
                                        .font(.caption.monospacedDigit())
                                        .foregroundColor(.secondary)
                                }
                                ProgressView(value: progress, total: 1.0)
                            }
                            .padding(8)
                            .background(Color.blue.opacity(0.08))
                            .cornerRadius(8)
                        case .installing:
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(l10n.t("در حال نصب و راه‌اندازی مجدد برنامه...", "Installing update and relaunching..."))
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(8)
                        case .error(let msg):
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                Text(l10n.t("خطا در بررسی آپدیت: \(msg)", "Update check failed: \(msg)"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
        }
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
