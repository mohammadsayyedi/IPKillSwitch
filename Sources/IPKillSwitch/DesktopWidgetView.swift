import SwiftUI
import AppKit

final class WindowDragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragNSView {
        WindowDragNSView()
    }
    func updateNSView(_ nsView: WindowDragNSView, context: Context) {}
}

final class DraggableVisualEffectView: NSVisualEffectView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> DraggableVisualEffectView {
        let view = DraggableVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: DraggableVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct DesktopWidgetView: View {
    @ObservedObject var coordinator: AppCoordinator

    private var l10n: L10n { coordinator.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)
                    .shadow(color: statusColor.opacity(0.8), radius: 4)

                Image(systemName: statusIcon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(statusColor)

                Text(statusTitle)
                    .font(.caption.weight(.bold))
                    .foregroundColor(coordinator.protectionState == .triggered ? .red : .primary)
                    .lineLimit(1)

                Spacer()

                // Toggle Desktop vs Floating layer
                Button {
                    coordinator.settings.widgetLayerMode =
                        coordinator.settings.widgetLayerMode == .desktop ? .floating : .desktop
                } label: {
                    Image(systemName: coordinator.settings.widgetLayerMode == .floating ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(coordinator.settings.widgetLayerMode == .floating ? .blue : .secondary)
                }
                .buttonStyle(.plain)
                .help(
                    coordinator.settings.widgetLayerMode == .floating
                    ? l10n.t("حالت شناور (همیشه رو) — کلیک برای چسباندن به دسکتاپ", "Floating (Always on Top) — Click to pin to Desktop")
                    : l10n.t("چسبیده به دسکتاپ — کلیک برای همیشه رو بودن", "Pinned to Desktop — Click for Always on Top")
                )

                Button {
                    coordinator.manualRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(coordinator.isCheckingNow)
                .help(l10n.t("بروزرسانی", "Refresh"))
            }

            // Big Public IP + Flag
            HStack(alignment: .center, spacing: 8) {
                if !coordinator.snapshot.countryFlag.isEmpty {
                    Text(coordinator.snapshot.countryFlag)
                        .font(.system(size: 24))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(coordinator.snapshot.publicIP)
                        .font(.system(size: 17, weight: .bold, design: .monospaced))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .environment(\.layoutDirection, .leftToRight)

                    let sub = [coordinator.snapshot.isp, coordinator.snapshot.locationSummary]
                        .filter { !$0.isEmpty }
                        .joined(separator: " • ")
                    Text(sub.isEmpty ? l10n.t("IP عمومی فعلی", "Current Public IP") : sub)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if coordinator.snapshot.publicIP != "—" {
                    Button {
                        coordinator.copyToClipboard(coordinator.snapshot.publicIP)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(l10n.t("کپی IP", "Copy IP"))
                }
            }

            // Compact Wi-Fi / Gateway / DNS strip
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Label(coordinator.snapshot.wifiSSID, systemImage: "wifi")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)

                    Spacer()

                    if coordinator.snapshot.vpnActive {
                        Label("VPN", systemImage: "lock.shield.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.green)
                    }
                }

                HStack(spacing: 8) {
                    Text("↓ \(TrafficMonitor.formatRate(coordinator.traffic.totalRateIn))")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(.green)
                    Text("↑ \(TrafficMonitor.formatRate(coordinator.traffic.totalRateOut))")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(.orange)
                    Spacer()
                    Text("GW: \(coordinator.snapshot.gatewayIP)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.06))
            .cornerRadius(9)

            // Action Button
            if coordinator.protectionState == .triggered {
                Button {
                    coordinator.restoreNetworkAndDisarm()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                        Text(l10n.t("وصل مجدد اینترنت", "Restore Internet"))
                            .fontWeight(.semibold)
                    }
                    .font(.caption)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            } else {
                Button {
                    coordinator.toggleArm()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: coordinator.protectionState == .armed ? "shield.slash.fill" : "shield.checkered")
                        Text(
                            coordinator.protectionState == .armed
                            ? l10n.t("غیرفعال کردن قفل", "Disarm Protection")
                            : l10n.t("قفل IP و فعال‌سازی", "Lock IP & Arm")
                        )
                        .fontWeight(.semibold)
                    }
                    .font(.caption)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .tint(coordinator.protectionState == .armed ? .orange : .blue)
            }
        }
        .padding(14)
        .frame(width: 286, height: 186)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                statusColor.opacity(coordinator.protectionState == .triggered ? 0.14 : 0.05)
                WindowDragArea()
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(statusColor.opacity(coordinator.protectionState == .disarmed ? 0.25 : 0.65), lineWidth: 1.5)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 14, x: 0, y: 6)
        .padding(12)
        .environment(\.layoutDirection, coordinator.settings.language.isRTL ? .rightToLeft : .leftToRight)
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
        case .disarmed: return l10n.t("غیرفعال (آرشیو فعال)", "Disarmed")
        case .armed: return l10n.t("قفل و محافظت فعال", "Armed & Protected")
        case .triggered: return l10n.t("کیل سوییچ فعال شد!", "KILL SWITCH LOCKED!")
        }
    }
}
