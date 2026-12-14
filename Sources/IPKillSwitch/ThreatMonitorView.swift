import SwiftUI

enum ThreatFilterMode: String, CaseIterable, Identifiable {
    case all
    case threatsOnly
    case unsignedOnly
    case highUpload
    case externalOnly

    var id: String { rawValue }

    func label(l10n: L10n) -> String {
        switch self {
        case .all: return l10n.t("همه", "All")
        case .threatsOnly: return l10n.t("تهدیدها", "Threats")
        case .unsignedOnly: return l10n.t("بدون امضا", "Unsigned")
        case .highUpload: return l10n.t("آپلود بالا", "High Upload")
        case .externalOnly: return l10n.t("خارجی", "External")
        }
    }
}

private final class ThreatMonitorUIState: ObservableObject {
    @Published var filter: ThreatFilterMode = .all
    @Published var searchText: String = ""
    @Published var selectedConnectionID: String? = nil
    @Published var pendingKill: OutboundConnectionRecord? = nil
    @Published var showListsSheet: Bool = false
    @Published var showPersistenceSheet: Bool = false
    @Published var manualBlockIP: String = ""
}

struct ThreatMonitorView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var monitor: ThreatMonitorController
    @StateObject private var ui = ThreatMonitorUIState()

    private var l10n: L10n { coordinator.l10n }

    private var filteredConnections: [OutboundConnectionRecord] {
        monitor.connections.filter { conn in
            switch ui.filter {
            case .all:
                break
            case .threatsOnly:
                guard conn.severity >= .suspicious else { return false }
            case .unsignedOnly:
                guard !conn.signatureStatus.isTrustedSignature else { return false }
            case .highUpload:
                guard conn.bytesOut >= 512 * 1024 else { return false }
            case .externalOnly:
                guard !ThreatScannerService.isPrivateOrLocalIP(conn.remoteIP) else { return false }
            }

            let q = ui.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                return conn.processName.lowercased().contains(q)
                    || conn.remoteIP.lowercased().contains(q)
                    || (conn.remoteHostname ?? "").lowercased().contains(q)
                    || conn.executablePath.lowercased().contains(q)
                    || "\(conn.remotePort)".contains(q)
            }
            return true
        }
    }

    private var selectedConnection: OutboundConnectionRecord? {
        guard let id = ui.selectedConnectionID else { return nil }
        return monitor.connections.first(where: { $0.id == id })
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top KPI Strip
            HStack(spacing: 12) {
                ThreatKPICard(
                    title: l10n.t("اتصال‌های خروجی", "Active Outbound"),
                    value: "\(monitor.connections.count)",
                    icon: "network",
                    color: .blue
                )
                ThreatKPICard(
                    title: l10n.t("تهدیدها و بات‌ها", "Threats & Bots"),
                    value: "\(monitor.totalThreatCount)",
                    subtitle: monitor.criticalCount > 0
                        ? l10n.t("\(monitor.criticalCount) بحرانی", "\(monitor.criticalCount) critical")
                        : l10n.t("تحت پایش", "Monitoring"),
                    icon: "exclamationmark.shield.fill",
                    color: monitor.criticalCount > 0 ? .red : (monitor.suspiciousCount > 0 ? .orange : .green)
                )
                ThreatKPICard(
                    title: l10n.t("بدون امضای معتبر", "Unsigned Outbound"),
                    value: "\(monitor.unsignedExternalCount)",
                    icon: "signature",
                    color: monitor.unsignedExternalCount > 0 ? .orange : .green
                )
                ThreatKPICard(
                    title: l10n.t("کل دیتای خروجی", "Outbound Data"),
                    value: ByteCountFormatter.string(fromByteCount: Int64(monitor.totalOutboundBytes), countStyle: .binary),
                    icon: "arrow.up.circle.fill",
                    color: .purple
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            // Action feedback bar if present
            if let msg = monitor.lastActionMessage {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(.blue)
                    Text(msg)
                        .font(.caption)
                    Spacer()
                    Button {
                        monitor.lastActionMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.blue.opacity(0.1))
            }

            // Filter & Controls Bar
            HStack(spacing: 10) {
                Picker("", selection: $ui.filter) {
                    ForEach(ThreatFilterMode.allCases) { mode in
                        Text(mode.label(l10n: l10n)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)

                TextField(l10n.t("جستجو: برنامه، IP، دامنه، پورت...", "Search process, IP, domain, port..."), text: $ui.searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 160)

                Spacer()

                Button {
                    ui.showPersistenceSheet = true
                } label: {
                    Label(
                        l10n.t("اجرای خودکار (\(monitor.suspiciousPersistenceCount))", "Persistence (\(monitor.suspiciousPersistenceCount))"),
                        systemImage: "bolt.badge.clock"
                    )
                }
                .controlSize(.small)
                .tint(monitor.suspiciousPersistenceCount > 0 ? .orange : nil)

                Button {
                    ui.showListsSheet = true
                } label: {
                    Label(
                        l10n.t("فیدها و مسدودها (\(monitor.blockedIPs.count))", "Feeds & Blocklist (\(monitor.blockedIPs.count))"),
                        systemImage: "hand.raised.fill"
                    )
                }
                .controlSize(.small)

                Button {
                    monitor.toggleMonitoring()
                } label: {
                    Image(systemName: monitor.isMonitoring ? "pause.fill" : "play.fill")
                }
                .controlSize(.small)
                .help(monitor.isMonitoring ? l10n.t("توقف موقت پایش", "Pause monitoring") : l10n.t("ادامه پایش", "Resume monitoring"))

                Button {
                    Task { await monitor.scanNow() }
                } label: {
                    HStack(spacing: 4) {
                        if monitor.isScanning {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(l10n.t("اسکن", "Scan"))
                    }
                }
                .controlSize(.small)
                .disabled(monitor.isScanning)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider()

            // Main Split: Connection List + Inspector
            HSplitView {
                VStack(spacing: 0) {
                    if filteredConnections.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 36))
                                .foregroundColor(.green.opacity(0.8))
                            Text(l10n.t("اتصال مشکوک یا منطبقی یافت نشد", "No matching outbound connections"))
                                .font(.headline)
                            Text(l10n.t("فیلتر را تغییر دهید یا منتظر اسکن بعدی بمانید.", "Change filter or wait for the next scan."))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(filteredConnections, selection: $ui.selectedConnectionID) { conn in
                            ThreatConnectionRow(
                                connection: conn,
                                isBlocked: monitor.blockedIPs.contains(conn.remoteIP),
                                l10n: l10n
                            )
                            .tag(conn.id)
                            .contextMenu {
                                Button(l10n.t("مسدود کردن IP (\(conn.remoteIP))", "Block IP (\(conn.remoteIP))")) {
                                    Task { await monitor.blockIP(conn.remoteIP, l10n: l10n) }
                                }
                                Button(l10n.t("بستن فوری برنامه (\(conn.processName))", "Kill Process (\(conn.processName))")) {
                                    ui.pendingKill = conn
                                }
                                Divider()
                                Button(l10n.t("نمایش فایل در Finder", "Reveal Binary in Finder")) {
                                    monitor.revealInFinder(path: conn.executablePath)
                                }
                                Button(l10n.t("افزودن به لیست مورد اعتماد", "Trust Process")) {
                                    Task { await monitor.trustProcess(conn.processName, l10n: l10n) }
                                }
                                Divider()
                                Button("VirusTotal (IP)") {
                                    monitor.openVirusTotalIP(conn.remoteIP)
                                }
                                Button("AbuseIPDB (IP)") {
                                    monitor.openAbuseIPDB(conn.remoteIP)
                                }
                                if let sha = conn.binarySHA256 {
                                    Button("VirusTotal (SHA-256)") {
                                        monitor.openVirusTotalHash(sha)
                                    }
                                }
                            }
                        }
                        .listStyle(.inset(alternatesRowBackgrounds: true))
                    }
                }
                .frame(minWidth: 460)

                // Inspector Panel
                if let conn = selectedConnection {
                    ThreatInspectorPanel(
                        connection: conn,
                        isBlocked: monitor.blockedIPs.contains(conn.remoteIP),
                        l10n: l10n,
                        onBlockIP: { Task { await monitor.blockIP(conn.remoteIP, l10n: l10n) } },
                        onUnblockIP: { Task { await monitor.unblockIP(conn.remoteIP, l10n: l10n) } },
                        onKill: { ui.pendingKill = conn },
                        onTrust: { Task { await monitor.trustProcess(conn.processName, l10n: l10n) } },
                        onReveal: { monitor.revealInFinder(path: conn.executablePath) },
                        onVirusTotalIP: { monitor.openVirusTotalIP(conn.remoteIP) },
                        onVirusTotalHash: { sha in monitor.openVirusTotalHash(sha) },
                        onAbuseIPDB: { monitor.openAbuseIPDB(conn.remoteIP) },
                        onRevealPersistence: { path in monitor.revealInFinder(path: path) }
                    )
                    .frame(minWidth: 310, idealWidth: 350, maxWidth: 430)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass.circle")
                            .font(.system(size: 34))
                            .foregroundColor(.secondary)
                        Text(l10n.t("یک اتصال را انتخاب کنید", "Select a Connection"))
                            .font(.headline)
                        Text(l10n.t(
                            "روی هر اتصال کلیک کنید تا مسیر فایل اجرایی، وضعیت امضا، دلیل هشدار تروجان/بات و حجم دیتای خروجی آن را ببینید و در صورت نیاز مسدود یا متوقف کنید.",
                            "Click any outbound connection to inspect its binary path, code signature, threat score reasons, and block or terminate it."
                        ))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                    }
                    .frame(minWidth: 280, idealWidth: 320, maxWidth: 400, maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
                }
            }
        }
        .confirmationDialog(
            l10n.t("بستن فوری پروسس؟", "Terminate Process?"),
            isPresented: Binding(
                get: { ui.pendingKill != nil },
                set: { if !$0 { ui.pendingKill = nil } }
            ),
            presenting: ui.pendingKill
        ) { conn in
            Button(l10n.t("بستن \(conn.processName) (PID \(conn.pid))", "Kill \(conn.processName) (PID \(conn.pid))"), role: .destructive) {
                Task { await monitor.killProcess(pid: conn.pid, name: conn.processName, l10n: l10n) }
                ui.pendingKill = nil
            }
            Button(l10n.t("انصراف", "Cancel"), role: .cancel) {
                ui.pendingKill = nil
            }
        } message: { conn in
            Text(l10n.t(
                "پروسس \(conn.processName) با شناسه \(conn.pid) در مسیر \(conn.executablePath) بلافاصله بسته خواهد شد.",
                "Process \(conn.processName) (PID \(conn.pid)) at \(conn.executablePath) will be immediately terminated."
            ))
        }
        .sheet(isPresented: $ui.showListsSheet) {
            ThreatListsSheet(monitor: monitor, ui: ui, l10n: l10n)
                .frame(minWidth: 560, minHeight: 480)
        }
        .sheet(isPresented: $ui.showPersistenceSheet) {
            PersistenceAuditSheet(monitor: monitor, ui: ui, l10n: l10n)
                .frame(minWidth: 620, minHeight: 460)
        }
    }
}

private struct ThreatKPICard: View {
    let title: String
    let value: String
    var subtitle: String? = nil
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.14))
                .cornerRadius(8)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value)
                        .font(.headline.bold())
                    if let sub = subtitle {
                        Text(sub)
                            .font(.caption2)
                            .foregroundColor(color)
                    }
                }
            }
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

private struct ThreatConnectionRow: View {
    let connection: OutboundConnectionRecord
    let isBlocked: Bool
    let l10n: L10n

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 2) {
                Image(systemName: connection.severity.icon)
                    .foregroundColor(connection.severity.color)
                    .font(.system(size: 15))
                Text("\(connection.threatScore)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(connection.severity.color)
            }
            .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(connection.processName)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    Text("PID \(connection.pid)")
                        .font(.caption2.monospaced())
                        .foregroundColor(.secondary)
                    if isBlocked {
                        Text(l10n.t("مسدود", "BLOCKED"))
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.red.opacity(0.2))
                            .foregroundColor(.red)
                            .cornerRadius(4)
                    }
                    if connection.persistenceEntry != nil {
                        Text(l10n.t("خوداجرا", "PERSISTENT"))
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.purple.opacity(0.2))
                            .foregroundColor(.purple)
                            .cornerRadius(4)
                    }
                }
                HStack(spacing: 5) {
                    Circle()
                        .fill(connection.signatureStatus.color)
                        .frame(width: 7, height: 7)
                    Text(connection.signatureStatus.displayName(l10n: l10n))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(connection.remoteDisplay)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
                HStack(spacing: 6) {
                    if let geo = connection.geoIP {
                        Text(geo.shortSummary)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Text("\(connection.protocolType) • \(connection.state)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            VStack(alignment: .trailing, spacing: 2) {
                if connection.bytesOutPerSec >= 1024 {
                    Text("↑ \(connection.formattedOutRate)")
                        .font(.system(.caption, design: .monospaced).bold())
                        .foregroundColor(.orange)
                } else {
                    Text("↑ \(connection.formattedBytesOut)")
                        .font(.system(.caption, design: .monospaced).bold())
                        .foregroundColor(connection.bytesOut > 1024 * 1024 ? .orange : .primary)
                }
                Text("↓ \(connection.formattedBytesIn)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            .frame(width: 90, alignment: .trailing)
            .environment(\.layoutDirection, .leftToRight)
        }
        .padding(.vertical, 3)
    }
}

private struct ThreatInspectorPanel: View {
    let connection: OutboundConnectionRecord
    let isBlocked: Bool
    let l10n: L10n
    let onBlockIP: () -> Void
    let onUnblockIP: () -> Void
    let onKill: () -> Void
    let onTrust: () -> Void
    let onReveal: () -> Void
    let onVirusTotalIP: () -> Void
    let onVirusTotalHash: (String) -> Void
    let onAbuseIPDB: () -> Void
    let onRevealPersistence: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: connection.severity.icon)
                        .font(.title2)
                        .foregroundColor(connection.severity.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(connection.processName)
                            .font(.headline)
                        Text("\(connection.severity.title(l10n: l10n)) (\(connection.threatScore)/100)")
                            .font(.caption.bold())
                            .foregroundColor(connection.severity.color)
                    }
                    Spacer()
                }

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        if isBlocked {
                            Button(action: onUnblockIP) {
                                Label(l10n.t("رفع مسدودیت IP", "Unblock IP"), systemImage: "checkmark.circle")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button(action: onBlockIP) {
                                Label(l10n.t("مسدود کردن IP", "Block IP"), systemImage: "hand.raised.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                        }

                        Button(action: onKill) {
                            Label(l10n.t("بستن پروسس", "Kill Process"), systemImage: "xmark.octagon")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                    }

                    HStack(spacing: 8) {
                        Button(action: onTrust) {
                            Label(l10n.t("مورد اعتماد", "Trust Process"), systemImage: "checkmark.shield")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button(action: onReveal) {
                            Label(l10n.t("نمایش فایل", "Reveal Binary"), systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    HStack(spacing: 6) {
                        Button("VirusTotal IP", action: onVirusTotalIP)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                        Button("AbuseIPDB", action: onAbuseIPDB)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                        if let sha = connection.binarySHA256 {
                            Button("VT Hash") { onVirusTotalHash(sha) }
                                .controlSize(.small)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }

                if let persist = connection.persistenceEntry {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label(l10n.t("اجرای خودکار شناسایی شد (\(persist.scope.title(l10n: l10n)))", "Persistence Detected (\(persist.scope.title(l10n: l10n)))"), systemImage: "bolt.badge.clock")
                                .font(.caption.bold())
                                .foregroundColor(.purple)
                            Spacer()
                            Button(l10n.t("نمایش Plist", "Reveal Plist")) {
                                onRevealPersistence(persist.plistPath)
                            }
                            .controlSize(.mini)
                        }
                        Text(persist.plistPath)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.secondary)
                            .textSelection(.enabled)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.purple.opacity(0.10)))
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.t("تحلیل تهدید و دلیل هشدار", "Threat Analysis"))
                        .font(.subheadline.bold())

                    if connection.reasons.isEmpty {
                        Label(l10n.t("نشانه مشکوکی مشاهده نشد.", "No suspicious indicators detected."), systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(.green)
                    } else {
                        ForEach(connection.reasons) { reason in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(l10n.t(reason.titleFA, reason.titleEN))
                                        .font(.caption.bold())
                                    Spacer()
                                    if reason.points > 0 {
                                        Text("+\(reason.points)")
                                            .font(.caption2.monospaced().bold())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.orange.opacity(0.2))
                                            .foregroundColor(.orange)
                                            .cornerRadius(4)
                                    }
                                }
                                Text(l10n.t(reason.detailFA, reason.detailEN))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 5) {
                    Text(l10n.t("جزئیات فنی اتصال", "Technical Details"))
                        .font(.subheadline.bold())

                    InfoLine(label: "PID / User", value: "\(connection.pid) (\(connection.user))")
                    InfoLine(label: l10n.t("پروسس والد", "Parent Proc"), value: "\(connection.parentProcessName) (PPID \(connection.parentPID))")
                    InfoLine(label: l10n.t("امضا", "Signature"), value: connection.signatureStatus.displayName(l10n: l10n))
                    InfoLine(label: l10n.t("مقصد", "Remote"), value: "\(connection.remoteIP):\(connection.remotePort)")
                    if let geo = connection.geoIP {
                        InfoLine(label: l10n.t("موقعیت", "GeoIP"), value: "\(geo.flagEmoji) \(geo.locationLine)")
                        if !geo.org.isEmpty || !geo.isp.isEmpty {
                            InfoLine(label: l10n.t("سازمان / ISP", "Org / ISP"), value: !geo.org.isEmpty ? geo.org : geo.isp)
                        }
                        if !geo.asn.isEmpty {
                            InfoLine(label: "ASN", value: geo.asn)
                        }
                    }
                    if let host = connection.remoteHostname {
                        InfoLine(label: l10n.t("دامنه", "Hostname"), value: host)
                    }
                    InfoLine(label: l10n.t("سرعت لحظه‌ای", "Live Rate"), value: "↑ \(connection.formattedOutRate) / ↓ \(connection.formattedInRate)")
                    InfoLine(label: l10n.t("ارسالی (↑)", "Sent (↑)"), value: connection.formattedBytesOut)
                    InfoLine(label: l10n.t("دریافتی (↓)", "Received (↓)"), value: connection.formattedBytesIn)
                    InfoLine(label: l10n.t("چرخه‌های اتصال", "Reconnects"), value: "\(connection.beaconCount)x")

                    if !connection.commandLine.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t("آرگومان‌های خط فرمان (Command Line)", "Command-Line Arguments"))
                                .font(.caption2.bold())
                                .foregroundColor(.secondary)
                            Text(connection.commandLine)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        .padding(.top, 4)
                    }

                    if let sha = connection.binarySHA256 {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Binary SHA-256")
                                .font(.caption2.bold())
                                .foregroundColor(.secondary)
                            Text(sha)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        .padding(.top, 4)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.t("مسیر فایل اجرایی", "Executable Path"))
                            .font(.caption2.bold())
                            .foregroundColor(.secondary)
                        Text(connection.executablePath)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    .padding(.top, 4)
                }
            }
            .padding(14)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }
}

private struct InfoLine: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
                .frame(width: 88, alignment: .leading)
            Text(value)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .environment(\.layoutDirection, .leftToRight)
            Spacer()
        }
    }
}

private struct ThreatListsSheet: View {
    @ObservedObject var monitor: ThreatMonitorController
    @ObservedObject var ui: ThreatMonitorUIState
    let l10n: L10n

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(l10n.t("فیدهای Threat Intelligence، IPهای مسدود و لیست سفید", "Threat Intel Feeds, Blocked IPs & Trusted Processes"))
                    .font(.headline)
                Spacer()
                Button(l10n.t("بستن", "Done")) {
                    ui.showListsSheet = false
                }
                .buttonStyle(.borderedProminent)
            }

            // Auto-Block Critical Threats Toggle
            Toggle(isOn: $monitor.autoBlockCriticalThreats) {
                Text(l10n.t("مسدودسازی خودکار IP تهدیدهای بحرانی (امتیاز ≥ ۶۰)", "Auto-Block Critical Threat IPs (Score ≥ 60)"))
                    .font(.subheadline.weight(.medium))
            }

            // Threat Intelligence Feeds
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(l10n.t("فیدهای خودکار شناسایی بدافزار (\(monitor.downloadedFeedIPs.count) شاخص)", "Auto-Updating Threat Intel Feeds (\(monitor.downloadedFeedIPs.count) indicators)"), systemImage: "antenna.radiowaves.left.and.right")
                        .font(.subheadline.bold())
                    Spacer()
                    Button {
                        Task { await monitor.updateThreatFeeds(l10n: l10n) }
                    } label: {
                        HStack(spacing: 4) {
                            if monitor.isUpdatingFeeds {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text(l10n.t("به‌روزرسانی فیدها", "Update Feeds"))
                        }
                    }
                    .controlSize(.small)
                    .disabled(monitor.isUpdatingFeeds)
                }

                ForEach(monitor.threatFeeds) { feed in
                    HStack(spacing: 8) {
                        Toggle("", isOn: Binding(
                            get: { feed.isEnabled },
                            set: { monitor.toggleThreatFeed(id: feed.id, enabled: $0, l10n: l10n) }
                        ))
                        .labelsHidden()
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(feed.name).font(.caption.bold())
                                if feed.entryCount > 0 {
                                    Text("\(feed.entryCount)")
                                        .font(.caption2.monospaced())
                                        .padding(.horizontal, 5)
                                        .background(Color.orange.opacity(0.18))
                                        .foregroundColor(.orange)
                                        .cornerRadius(4)
                                }
                            }
                            Text(l10n.t(feed.descriptionFA, feed.descriptionEN))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if let err = feed.lastError {
                            Text(err).font(.caption2).foregroundColor(.red).lineLimit(1)
                        } else if let updated = feed.lastUpdated {
                            Text(updated, style: .relative).font(.caption2).foregroundColor(.secondary)
                        }
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))

            HStack {
                TextField(l10n.t("افزودن IP برای مسدودسازی...", "Enter IP to block..."), text: $ui.manualBlockIP)
                    .textFieldStyle(.roundedBorder)
                Button(l10n.t("مسدود کن", "Block")) {
                    let ip = ui.manualBlockIP
                    ui.manualBlockIP = ""
                    Task { await monitor.blockIP(ip, l10n: l10n) }
                }
                .disabled(!ThreatScannerService.isValidIP(ui.manualBlockIP))
            }

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.t("IPهای مسدودشده", "Blocked IPs"))
                        .font(.subheadline.bold())
                    List {
                        ForEach(monitor.blockedIPs.sorted(), id: \.self) { ip in
                            HStack {
                                Text(ip).font(.system(.caption, design: .monospaced))
                                Spacer()
                                Button(l10n.t("حذف", "Remove")) {
                                    Task { await monitor.unblockIP(ip, l10n: l10n) }
                                }
                                .controlSize(.mini)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.t("برنامه‌های مورد اعتماد", "Trusted Processes"))
                        .font(.subheadline.bold())
                    List {
                        ForEach(monitor.trustedProcesses.sorted(), id: \.self) { proc in
                            HStack {
                                Text(proc).font(.system(.caption, design: .monospaced))
                                Spacer()
                                Button(l10n.t("حذف", "Remove")) {
                                    Task { await monitor.untrustProcess(proc) }
                                }
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }
        }
        .padding(18)
        .environment(\.layoutDirection, l10n.lang.isRTL ? .rightToLeft : .leftToRight)
    }
}

private final class PersistenceSheetUIState: ObservableObject {
    @Published var onlySuspicious: Bool = false
    @Published var searchText: String = ""
}

private struct PersistenceAuditSheet: View {
    @ObservedObject var monitor: ThreatMonitorController
    @ObservedObject var ui: ThreatMonitorUIState
    @StateObject private var sheetUI = PersistenceSheetUIState()
    let l10n: L10n

    private var filtered: [PersistenceEntry] {
        monitor.persistenceItems.filter { item in
            if sheetUI.onlySuspicious && !item.isSuspicious { return false }
            let q = sheetUI.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                return item.label.lowercased().contains(q)
                    || item.executablePath.lowercased().contains(q)
                    || item.plistPath.lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(l10n.t("بررسی اجرای خودکار سیستم (LaunchAgents / Daemons / Cron)", "Persistence Auditor (LaunchAgents / Daemons / Cron)"), systemImage: "bolt.badge.clock")
                    .font(.headline)
                Spacer()
                Button {
                    Task { await monitor.scanPersistence() }
                } label: {
                    if monitor.isScanningPersistence {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(l10n.t("اسکن مجدد", "Rescan"), systemImage: "arrow.clockwise")
                    }
                }
                .controlSize(.small)
                .disabled(monitor.isScanningPersistence)

                Button(l10n.t("بستن", "Done")) {
                    ui.showPersistenceSheet = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            HStack(spacing: 10) {
                Toggle(l10n.t("فقط موارد مشکوک", "Suspicious Only"), isOn: $sheetUI.onlySuspicious)
                    .toggleStyle(.checkbox)
                TextField(l10n.t("جستجو در فایل‌ها و مسیرها...", "Search labels or paths..."), text: $sheetUI.searchText)
                    .textFieldStyle(.roundedBorder)
            }

            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 32))
                        .foregroundColor(.green)
                    Text(l10n.t("مورد مشکوک یا مطابقی یافت نشد", "No matching persistence entries"))
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filtered) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: item.isSuspicious ? "exclamationmark.triangle.fill" : "bolt.circle.fill")
                            .foregroundColor(item.isSuspicious ? .red : item.scope.color)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(item.label).font(.caption.bold())
                                Text(item.scope.title(l10n: l10n))
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .background(item.scope.color.opacity(0.16))
                                    .foregroundColor(item.scope.color)
                                    .cornerRadius(4)
                                if item.keepAlive {
                                    Text("KeepAlive")
                                        .font(.caption2)
                                        .foregroundColor(.orange)
                                }
                            }
                            if !item.executablePath.isEmpty {
                                Text(item.executablePath)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .lineLimit(2)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            if let fa = item.suspicionReasonFA, let en = item.suspicionReasonEN {
                                Text(l10n.t(fa, en))
                                    .font(.caption2)
                                    .foregroundColor(.red)
                            }
                        }
                        Spacer()
                        if item.scope != .cronJob {
                            Button(l10n.t("نمایش", "Reveal")) {
                                monitor.revealInFinder(path: item.plistPath)
                            }
                            .controlSize(.mini)
                            Button(l10n.t("غیرفعال", "Unload"), role: .destructive) {
                                Task { await monitor.unloadPersistence(item, l10n: l10n) }
                            }
                            .controlSize(.mini)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(18)
        .environment(\.layoutDirection, l10n.lang.isRTL ? .rightToLeft : .leftToRight)
    }
}
