import SwiftUI

enum ArchiveFilter: String, CaseIterable, Identifiable {
    case all
    case triggered
    case ipChanges
    case wifiChanges

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.all, .persian): return "همه"
        case (.all, .english): return "All"
        case (.triggered, .persian): return "کیل سوییچ‌ها"
        case (.triggered, .english): return "Triggered"
        case (.ipChanges, .persian): return "تغییر IP"
        case (.ipChanges, .english): return "IP Changes"
        case (.wifiChanges, .persian): return "تغییر Wi-Fi"
        case (.wifiChanges, .english): return "Wi-Fi Changes"
        }
    }
}

final class ArchiveViewState: ObservableObject {
    @Published var searchText: String = ""
    @Published var selectedFilter: ArchiveFilter = .all
    @Published var showClearConfirm: Bool = false
}

struct ArchiveView: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var ui = ArchiveViewState()

    private var l10n: L10n { coordinator.l10n }

    private var filteredEntries: [IPArchiveEntry] {
        coordinator.archive.filter { entry in
            switch ui.selectedFilter {
            case .all:
                break
            case .triggered:
                if !entry.killSwitchTriggered { return false }
            case .ipChanges:
                if entry.eventType != .publicIPChanged && entry.eventType != .localIPChanged { return false }
            case .wifiChanges:
                if entry.eventType != .wifiChanged { return false }
            }

            if ui.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                return true
            }
            let q = ui.searchText.lowercased()
            return entry.publicIP.lowercased().contains(q)
                || (entry.previousPublicIP?.lowercased().contains(q) ?? false)
                || entry.localIP.lowercased().contains(q)
                || entry.wifiSSID.lowercased().contains(q)
                || (entry.isp?.lowercased().contains(q) ?? false)
                || (entry.location?.lowercased().contains(q) ?? false)
                || (entry.note?.lowercased().contains(q) ?? false)
        }
    }

    private var uniquePublicIPsCount: Int {
        Set(coordinator.archive.map { $0.publicIP }.filter { $0 != "—" }).count
    }

    private var uniqueWiFiCount: Int {
        Set(coordinator.archive.map { $0.wifiSSID }.filter { $0 != "—" && $0 != "Wi-Fi Off" }).count
    }

    private var triggeredCount: Int {
        coordinator.archive.filter { $0.killSwitchTriggered }.count
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                // Stats Cards
                HStack(spacing: 12) {
                    statCard(
                        title: l10n.t("کل رکوردها", "Total Logs"),
                        value: "\(coordinator.archive.count)",
                        icon: "clock.arrow.circlepath",
                        color: .blue
                    )
                    statCard(
                        title: l10n.t("IPهای یکتا", "Unique IPs"),
                        value: "\(uniquePublicIPsCount)",
                        icon: "globe",
                        color: .indigo
                    )
                    statCard(
                        title: l10n.t("شبکه‌های Wi-Fi", "Wi-Fi Networks"),
                        value: "\(uniqueWiFiCount)",
                        icon: "wifi",
                        color: .teal
                    )
                    statCard(
                        title: l10n.t("تعداد کیل سوییچ", "Kill Switches"),
                        value: "\(triggeredCount)",
                        icon: "exclamationmark.shield.fill",
                        color: .red
                    )
                }

                // Search, Filter & Export Toolbar
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                        TextField(l10n.t("جستجو در IP، Wi-Fi، ISP...", "Search IP, Wi-Fi, ISP..."), text: $ui.searchText)
                            .textFieldStyle(.plain)
                        if !ui.searchText.isEmpty {
                            Button {
                                ui.searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .cornerRadius(8)

                    Picker("", selection: $ui.selectedFilter) {
                        ForEach(ArchiveFilter.allCases) { filter in
                            Text(filter.title(lang: coordinator.settings.language)).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 330)

                    Menu {
                        Button {
                            coordinator.exportArchiveCSV()
                        } label: {
                            Label(l10n.t("خروجی CSV", "Export CSV"), systemImage: "tablecells")
                        }
                        Button {
                            coordinator.exportArchiveJSON()
                        } label: {
                            Label(l10n.t("خروجی JSON", "Export JSON"), systemImage: "doc.text")
                        }
                        Divider()
                        Button(role: .destructive) {
                            ui.showClearConfirm = true
                        } label: {
                            Label(l10n.t("پاک کردن کل آرشیو", "Clear All Archive"), systemImage: "trash")
                        }
                    } label: {
                        Label(l10n.t("خروجی / مدیریت", "Export"), systemImage: "square.and.arrow.up")
                    }
                    .menuStyle(.borderedButton)
                    .fixedSize()
                }

                // Archive List
                if filteredEntries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tray")
                            .font(.system(size: 38))
                            .foregroundColor(.secondary)
                        Text(l10n.t("هنوز رکوردی در آرشیو نیست", "No archive records found"))
                            .font(.headline)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredEntries) { entry in
                            archiveRow(entry)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(18)
        }
        .alert(
            l10n.t("پاک کردن آرشیو IP؟", "Clear IP Archive?"),
            isPresented: $ui.showClearConfirm
        ) {
            Button(l10n.t("انصراف", "Cancel"), role: .cancel) {}
            Button(l10n.t("پاک کن", "Clear"), role: .destructive) {
                coordinator.clearArchive()
            }
        } message: {
            Text(l10n.t("تمام تاریخچه IPهای ثبت‌شده حذف خواهد شد.", "All recorded IP history will be permanently deleted."))
        }
    }

    @ViewBuilder
    private func statCard(title: String, value: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.14))
                .cornerRadius(8)

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.title3.bold().monospacedDigit())
                Text(title)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(10)
    }

    @ViewBuilder
    private func archiveRow(_ entry: IPArchiveEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: entry.eventType.symbolName)
                    .foregroundColor(entry.killSwitchTriggered ? .red : (entry.eventType == .restored ? .green : .blue))
                    .frame(width: 20)

                Text(entry.eventType.title(lang: coordinator.settings.language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(entry.killSwitchTriggered ? .red : .primary)

                if entry.killSwitchTriggered {
                    Text("KILL SWITCH")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.18))
                        .foregroundColor(.red)
                        .cornerRadius(4)
                }

                if entry.vpnActive {
                    Text("VPN")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.18))
                        .foregroundColor(.green)
                        .cornerRadius(4)
                }

                Spacer()

                Text(entry.timestamp.formatted(date: .abbreviated, time: .standard))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    Text(l10n.t("IP عمومی:", "Public:"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    let flag = entry.countryCode.map { AppInfo.flagEmoji(for: $0) } ?? ""
                    if let prev = entry.previousPublicIP, prev != "—", prev != entry.publicIP {
                        Text("\(prev) → \(flag.isEmpty ? "" : "\(flag) ")\(entry.publicIP)")
                            .font(.caption.monospaced().weight(.medium))
                            .environment(\.layoutDirection, .leftToRight)
                    } else {
                        Text("\(flag.isEmpty ? "" : "\(flag) ")\(entry.publicIP)")
                            .font(.caption.monospaced().weight(.medium))
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }

                HStack(spacing: 4) {
                    Text(l10n.t("داخلی:", "Local:"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("\(entry.localIP) (\(entry.interfaceName))")
                        .font(.caption.monospaced())
                        .environment(\.layoutDirection, .leftToRight)
                }

                HStack(spacing: 4) {
                    Image(systemName: "wifi")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Text(entry.wifiSSID)
                        .font(.caption)
                        .lineLimit(1)
                }

                Spacer()

                if entry.publicIP != "—" {
                    Button {
                        coordinator.copyToClipboard(entry.publicIP)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help(l10n.t("کپی IP", "Copy IP"))

                    if !coordinator.settings.trustedPublicIPs.contains(entry.publicIP) {
                        Button {
                            coordinator.addTrustedIP(entry.publicIP)
                        } label: {
                            Image(systemName: "checkmark.seal")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help(l10n.t("افزودن به IPهای مجاز", "Add to Trusted IPs"))
                    }
                }
            }

            if (entry.gatewayIP != nil && !entry.gatewayIP!.isEmpty) || (entry.dnsServers != nil && !entry.dnsServers!.isEmpty) {
                HStack(spacing: 12) {
                    if let gw = entry.gatewayIP, !gw.isEmpty {
                        Label("GW: \(gw)", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.caption2.monospaced())
                            .foregroundColor(.secondary)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    if let dns = entry.dnsServers, !dns.isEmpty {
                        Label("DNS: \(dns.prefix(2).joined(separator: ", "))", systemImage: "server.rack")
                            .font(.caption2.monospaced())
                            .foregroundColor(.secondary)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
            }

            if let isp = entry.isp, !isp.isEmpty || (entry.location != nil && !entry.location!.isEmpty) {
                HStack(spacing: 10) {
                    if let loc = entry.location, !loc.isEmpty {
                        Label(loc, systemImage: "mappin.and.ellipse")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    if !isp.isEmpty {
                        Label(isp, systemImage: "building.2")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }

            if let note = entry.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            if !entry.actionsTaken.isEmpty {
                HStack(spacing: 6) {
                    ForEach(entry.actionsTaken, id: \.self) { action in
                        Text(action)
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14))
                            .foregroundColor(.orange)
                            .cornerRadius(4)
                    }
                }
            }
        }
        .padding(11)
        .background(
            entry.killSwitchTriggered
            ? Color.red.opacity(0.07)
            : Color(nsColor: .controlBackgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(entry.killSwitchTriggered ? Color.red.opacity(0.35) : Color.clear, lineWidth: 1)
        )
        .cornerRadius(10)
    }
}
