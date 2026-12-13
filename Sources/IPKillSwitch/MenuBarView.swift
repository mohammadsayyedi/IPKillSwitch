import SwiftUI

struct MenuBarView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.openWindow) private var openWindow

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header Status Banner
            HStack(spacing: 10) {
                Image(systemName: statusIcon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(statusColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle)
                        .font(.headline)
                        .foregroundColor(.primary)
                    Text(statusSubtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button {
                    coordinator.manualRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.borderless)
                .disabled(coordinator.isCheckingNow)
                .help(l10n.t("بروزرسانی وضعیت شبکه", "Refresh network status"))
            }
            .padding(10)
            .background(statusColor.opacity(0.12))
            .cornerRadius(10)

            // Current Network Info Card
            VStack(spacing: 6) {
                infoRow(
                    icon: "globe",
                    label: l10n.t("IP عمومی", "Public IP"),
                    value: coordinator.snapshot.countryFlag.isEmpty
                        ? coordinator.snapshot.publicIP
                        : "\(coordinator.snapshot.countryFlag) \(coordinator.snapshot.publicIP)",
                    copyable: true,
                    rawCopyValue: coordinator.snapshot.publicIP
                )
                Divider()
                infoRow(
                    icon: "network",
                    label: l10n.t("IP داخلی", "Local IP"),
                    value: "\(coordinator.snapshot.localIP) (\(coordinator.snapshot.interfaceName))",
                    copyable: false
                )
                Divider()
                infoRow(
                    icon: "point.3.connected.trianglepath.dotted",
                    label: l10n.t("روتر / Gateway", "Gateway"),
                    value: coordinator.snapshot.gatewayIP,
                    copyable: false
                )
                Divider()
                infoRow(
                    icon: "server.rack",
                    label: "DNS",
                    value: coordinator.snapshot.dnsSummary,
                    copyable: false
                )
                Divider()
                infoRow(
                    icon: "wifi",
                    label: l10n.t("شبکه Wi-Fi", "Wi-Fi"),
                    value: coordinator.snapshot.wifiSSID,
                    copyable: false
                )
                Divider()
                infoRow(
                    icon: "arrow.up.arrow.down",
                    label: l10n.t("سرعت زنده", "Live Speed"),
                    value: "↓ \(TrafficMonitor.formatRate(coordinator.traffic.totalRateIn))  ↑ \(TrafficMonitor.formatRate(coordinator.traffic.totalRateOut))",
                    copyable: false
                )
                if coordinator.snapshot.vpnActive {
                    Divider()
                    infoRow(
                        icon: "lock.shield.fill",
                        label: "VPN",
                        value: coordinator.snapshot.vpnInterfaces.joined(separator: ", "),
                        copyable: false,
                        valueColor: .green
                    )
                }
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(10)

            // Iran & Canada Live Time & Weather
            CompactWorldStatusView(status: coordinator.worldStatus)

            // Locked Baseline Info
            if coordinator.protectionState == .armed, let base = coordinator.baselineSnapshot {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                        .foregroundColor(.green)
                        .font(.caption)
                    Text(l10n.t("قفل روی:", "Locked on:"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(base.publicIP)
                        .font(.caption.monospaced())
                        .environment(\.layoutDirection, .leftToRight)
                    Spacer()
                }
                .padding(.horizontal, 4)
            }

            // Triggered Warning & Primary Action Button
            if coordinator.protectionState == .triggered {
                if let reason = coordinator.lastTriggerReason {
                    Text(reason)
                        .font(.caption)
                        .foregroundColor(.red)
                        .padding(.horizontal, 4)
                }
                Button {
                    coordinator.restoreNetworkAndDisarm()
                } label: {
                    HStack {
                        Image(systemName: "checkmark.shield.fill")
                        Text(l10n.t("وصل مجدد اینترنت و غیرفعال‌سازی", "Restore Internet & Disarm"))
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            } else {
                Button {
                    coordinator.toggleArm()
                } label: {
                    HStack {
                        Image(systemName: coordinator.protectionState == .armed ? "shield.slash.fill" : "shield.checkered")
                        Text(
                            coordinator.protectionState == .armed
                            ? l10n.t("غیرفعال کردن محافظت", "Disarm Kill Switch")
                            : l10n.t("قفل IP فعلی و فعال‌سازی کیل سوییچ", "Lock Current IP & Arm")
                        )
                        .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(coordinator.protectionState == .armed ? .orange : .blue)
            }

            // Recent IP Archive Preview
            if !coordinator.archive.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n.t("آخرین رویدادهای آرشیو", "Recent Archive"))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)

                    ForEach(coordinator.archive.prefix(3)) { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.eventType.symbolName)
                                .font(.caption2)
                                .foregroundColor(item.killSwitchTriggered ? .red : .secondary)
                            Text(item.publicIP)
                                .font(.caption.monospaced())
                                .environment(\.layoutDirection, .leftToRight)
                            Spacer()
                            Text(item.timestamp, style: .time)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(8)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
                .cornerRadius(8)
            }

            Divider()

            // Footer Actions
            HStack(spacing: 8) {
                Button {
                    NSApp.setActivationPolicy(.regular)
                    openWindow(id: "dashboard")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label(l10n.t("پنل کامل", "Dashboard"), systemImage: "macwindow")
                }
                .buttonStyle(.bordered)

                Button {
                    coordinator.settings.showDesktopWidget.toggle()
                } label: {
                    Image(systemName: coordinator.settings.showDesktopWidget ? "rectangle.inset.filled.on.rectangle" : "rectangle.on.rectangle")
                }
                .buttonStyle(.bordered)
                .help(l10n.t("نمایش/مخفی ویجت دسکتاپ", "Toggle Desktop Widget"))

                Spacer()

                Text("v\(AppInfo.version)")
                    .font(.caption2.monospaced())
                    .foregroundColor(.secondary)

                Button(role: .destructive) {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Text(l10n.t("خروج", "Quit"))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(14)
        .frame(width: 340)
        .environment(\.layoutDirection, coordinator.settings.language.isRTL ? .rightToLeft : .leftToRight)
    }

    @ViewBuilder
    private func infoRow(icon: String, label: String, value: String, copyable: Bool, rawCopyValue: String? = nil, valueColor: Color = .primary) -> some View {
        HStack {
            Label(label, systemImage: icon)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospaced().weight(.medium))
                .foregroundColor(valueColor)
                .lineLimit(1)
                .environment(\.layoutDirection, .leftToRight)
            if copyable && (rawCopyValue ?? value) != "—" {
                Button {
                    coordinator.copyToClipboard(rawCopyValue ?? value)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
            }
        }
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
        case .disarmed: return l10n.t("محافظت غیرفعال", "Protection Disarmed")
        case .armed: return l10n.t("محافظت فعال (قفل شده)", "Armed & Protected")
        case .triggered: return l10n.t("کیل سوییچ فعال شد!", "Kill Switch Triggered!")
        }
    }

    private var statusSubtitle: String {
        switch coordinator.protectionState {
        case .disarmed: return l10n.t("تغییرات فقط در آرشیو ثبت می‌شوند", "Changes are logged to archive only")
        case .armed: return l10n.t("هر تغییر IP یا Wi-Fi فوراً مسدود می‌شود", "Instant block on IP or Wi-Fi change")
        case .triggered: return l10n.t("اینترنت برای جلوگیری از نشت قطع شد", "Network blocked to prevent IP leak")
        }
    }
}
