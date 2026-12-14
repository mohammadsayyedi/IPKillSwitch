import SwiftUI

enum ConnectionFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case threatsOnly = "Threats Only"
    case unsigned = "Unsigned / Untrusted"
    case highUpload = "High Upload"
    case externalOnly = "External Only"

    var id: String { rawValue }
}

private final class ThreatMonitorViewModel: ObservableObject {
    @Published var selectedFilter: ConnectionFilter = .all
    @Published var searchText: String = ""
    @Published var selectedConnectionID: String? = nil
    @Published var pendingKillConnection: NetworkConnection? = nil
}

struct ThreatMonitorView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = ThreatMonitorViewModel()

    private var filteredConnections: [NetworkConnection] {
        appState.connections.filter { conn in
            switch vm.selectedFilter {
            case .all:
                break
            case .threatsOnly:
                guard conn.threatLevel >= .suspicious else { return false }
            case .unsigned:
                guard !conn.signatureStatus.isTrustedSignature else { return false }
            case .highUpload:
                guard conn.bytesOut >= 512 * 1024 || conn.bytesOutPerSec >= 50 * 1024 else { return false }
            case .externalOnly:
                guard !ThreatAnalyzer.isPrivateOrLocalIP(conn.remoteIP) else { return false }
            }

            let q = vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                let matchesName = conn.processName.lowercased().contains(q)
                let matchesIP = conn.remoteIP.lowercased().contains(q)
                let matchesHost = (conn.remoteHostname ?? "").lowercased().contains(q)
                let matchesGeo = (conn.remoteGeo?.shortLabel ?? "").lowercased().contains(q)
                let matchesPath = conn.executablePath.lowercased().contains(q)
                let matchesCmd = (conn.forensics?.commandLine ?? "").lowercased().contains(q)
                let matchesPort = "\(conn.remotePort)".contains(q)
                return matchesName || matchesIP || matchesHost || matchesGeo || matchesPath || matchesCmd || matchesPort
            }
            return true
        }
    }

    private var selectedConnection: NetworkConnection? {
        guard let id = vm.selectedConnectionID else { return nil }
        return appState.connections.first(where: { $0.id == id })
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top KPI Strip
            HStack(spacing: 12) {
                KPICard(
                    title: "Active Outbound",
                    value: "\(appState.connections.count)",
                    icon: "network",
                    color: .blue
                )
                KPICard(
                    title: "Threats / Bots",
                    value: "\(appState.totalThreatCount)",
                    subtitle: appState.criticalCount > 0 ? "\(appState.criticalCount) critical" : "Monitoring",
                    icon: "exclamationmark.shield.fill",
                    color: appState.criticalCount > 0 ? .red : (appState.suspiciousCount > 0 ? .orange : .green)
                )
                KPICard(
                    title: "Unsigned Outbound",
                    value: "\(appState.unsignedConnectionCount)",
                    icon: "signature",
                    color: appState.unsignedConnectionCount > 0 ? .orange : .green
                )
                KPICard(
                    title: "Live Upload Rate",
                    value: NetworkConnection.formatRate(appState.currentUploadRateBps),
                    subtitle: "Total ↑ \(ByteCountFormatter.string(fromByteCount: Int64(appState.totalOutboundBytes), countStyle: .binary))",
                    icon: "arrow.up.circle.fill",
                    color: .purple
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            // Interactive New-App Alert Banner (when enabled and untrusted app connects)
            if let alertConn = appState.pendingAppAlerts.first {
                HStack(spacing: 12) {
                    Image(systemName: "bell.badge.fill")
                        .foregroundColor(.orange)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("New Untrusted App Connecting: \(alertConn.processName) (PID \(alertConn.pid))")
                            .font(.subheadline.bold())
                        Text("Destination: \(alertConn.remoteDisplay) • Path: \(alertConn.executablePath)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("Allow App") {
                        Task { await appState.setAppRule(processName: alertConn.processName, executablePath: alertConn.executablePath, action: .allow) }
                    }
                    .controlSize(.small)
                    Button("Block & Kill") {
                        Task {
                            await appState.setAppRule(processName: alertConn.processName, executablePath: alertConn.executablePath, action: .block, autoKill: true)
                            await appState.killProcess(pid: alertConn.pid, name: alertConn.processName)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
                    Button {
                        appState.dismissAppAlert(processName: alertConn.processName)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.14))
                .overlay(Rectangle().frame(height: 1).foregroundColor(Color.orange.opacity(0.35)), alignment: .bottom)
            }

            // Filter & Controls Bar
            HStack(spacing: 10) {
                Picker("Filter", selection: $vm.selectedFilter) {
                    ForEach(ConnectionFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 460)

                TextField("Search process, IP, domain, country, cmd...", text: $vm.searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 180)

                Spacer()

                Toggle("Alert Mode", isOn: $appState.interactiveAlertMode)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help("Prompt to Allow or Block whenever a new untrusted app connects externally")

                Picker("Interval", selection: $appState.refreshInterval) {
                    Text("2s").tag(2.0)
                    Text("3s").tag(3.0)
                    Text("5s").tag(5.0)
                    Text("10s").tag(10.0)
                }
                .frame(width: 68)
                .help("Auto-scan interval")

                Button {
                    appState.toggleMonitoring()
                } label: {
                    Label(appState.isMonitoring ? "Pause" : "Resume", systemImage: appState.isMonitoring ? "pause.fill" : "play.fill")
                }
                .controlSize(.small)

                Button {
                    Task { await appState.performConnectionScan() }
                } label: {
                    HStack(spacing: 4) {
                        if appState.isScanning {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Scan")
                    }
                }
                .controlSize(.small)
                .disabled(appState.isScanning)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider()

            // Main Split: Connection List + Right Forensics Inspector
            HSplitView {
                // Connection List
                VStack(spacing: 0) {
                    if filteredConnections.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "checkmark.shield")
                                .font(.system(size: 36))
                                .foregroundColor(.secondary)
                            Text("No matching outbound connections")
                                .font(.headline)
                            Text("Try switching the filter or wait for the next scan cycle.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(filteredConnections, selection: $vm.selectedConnectionID) { conn in
                            ConnectionRowView(connection: conn, isBlocked: appState.blockedIPs.contains(conn.remoteIP))
                                .tag(conn.id)
                                .contextMenu {
                                    Button("Block Remote IP (\(conn.remoteIP))") {
                                        Task { await appState.blockIP(conn.remoteIP) }
                                    }
                                    Button("Block App (\(conn.processName))") {
                                        Task { await appState.setAppRule(processName: conn.processName, executablePath: conn.executablePath, action: .block, autoKill: true) }
                                    }
                                    Button("Kill Process (\(conn.processName))") {
                                        vm.pendingKillConnection = conn
                                    }
                                    Divider()
                                    Button("Lookup IP on VirusTotal") {
                                        appState.openVirusTotalIP(conn.remoteIP)
                                    }
                                    Button("Lookup IP on AbuseIPDB") {
                                        appState.openAbuseIPDB(conn.remoteIP)
                                    }
                                    if let hash = conn.forensics?.sha256 {
                                        Button("Lookup Binary SHA-256 on VirusTotal") {
                                            appState.openVirusTotalHash(hash)
                                        }
                                    }
                                    Divider()
                                    Button("Reveal Binary in Finder") {
                                        appState.revealInFinder(path: conn.executablePath)
                                    }
                                    Button("Trust / Allow Process (\(conn.processName))") {
                                        Task { await appState.trustProcess(conn.processName) }
                                    }
                                }
                        }
                        .listStyle(.inset(alternatesRowBackgrounds: true))
                    }
                }
                .frame(minWidth: 480)

                // Right Forensics Inspector Panel
                if let conn = selectedConnection {
                    ConnectionInspectorView(
                        connection: conn,
                        isBlocked: appState.blockedIPs.contains(conn.remoteIP),
                        appRule: appState.appFirewallRules[conn.processName],
                        onBlockIP: { Task { await appState.blockIP(conn.remoteIP) } },
                        onUnblockIP: { Task { await appState.unblockIP(conn.remoteIP) } },
                        onKillProcess: { vm.pendingKillConnection = conn },
                        onAllowApp: { Task { await appState.setAppRule(processName: conn.processName, executablePath: conn.executablePath, action: .allow) } },
                        onBlockApp: { Task { await appState.setAppRule(processName: conn.processName, executablePath: conn.executablePath, action: .block, autoKill: true) } },
                        onRevealInFinder: { appState.revealInFinder(path: conn.executablePath) },
                        onVirusTotalIP: { appState.openVirusTotalIP(conn.remoteIP) },
                        onAbuseIPDB: { appState.openAbuseIPDB(conn.remoteIP) },
                        onVirusTotalHash: { hash in appState.openVirusTotalHash(hash) }
                    )
                    .frame(minWidth: 320, idealWidth: 360, maxWidth: 440)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass.circle")
                            .font(.system(size: 34))
                            .foregroundColor(.secondary)
                        Text("Select a Connection")
                            .font(.headline)
                        Text("Inspect process forensics (Parent PID, command-line arguments, SHA-256 hash, LaunchAgent persistence), VirusTotal reputation, and Per-App firewall controls.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 400, maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
                }
            }
        }
        .confirmationDialog(
            "Terminate Process?",
            isPresented: Binding(
                get: { vm.pendingKillConnection != nil },
                set: { if !$0 { vm.pendingKillConnection = nil } }
            ),
            presenting: vm.pendingKillConnection
        ) { conn in
            Button("Kill \(conn.processName) (PID \(conn.pid))", role: .destructive) {
                Task { await appState.killProcess(pid: conn.pid, name: conn.processName) }
                vm.pendingKillConnection = nil
            }
            Button("Cancel", role: .cancel) {
                vm.pendingKillConnection = nil
            }
        } message: { conn in
            Text("This will immediately force-terminate \(conn.processName) (PID \(conn.pid)) running at \(conn.executablePath).")
        }
    }
}

private struct KPICard: View {
    let title: String
    let value: String
    var subtitle: String? = nil
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(value)
                        .font(.title3.bold())
                        .lineLimit(1)
                    if let sub = subtitle {
                        Text(sub)
                            .font(.caption2)
                            .foregroundColor(color)
                            .lineLimit(1)
                    }
                }
            }
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

private struct ConnectionRowView: View {
    let connection: NetworkConnection
    let isBlocked: Bool

    var body: some View {
        HStack(spacing: 12) {
            // Threat Badge
            VStack(spacing: 2) {
                Image(systemName: connection.threatLevel.icon)
                    .foregroundColor(connection.threatLevel.color)
                    .font(.system(size: 16))
                Text("\(connection.threatScore)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(connection.threatLevel.color)
            }
            .frame(width: 30)

            // Process & Signature
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(connection.processName)
                        .fontWeight(.semibold)
                    Text("PID \(connection.pid)")
                        .font(.caption2.monospaced())
                        .foregroundColor(.secondary)
                    if isBlocked {
                        BadgePill(text: "BLOCKED", color: .red)
                    }
                    if connection.forensics?.hasPersistence == true {
                        BadgePill(text: "PERSISTENT", color: .purple)
                    }
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(connection.signatureStatus.color)
                        .frame(width: 7, height: 7)
                    Text(connection.signatureStatus.displayName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 165, alignment: .leading)

            Spacer()

            // Remote Destination + GeoIP
            VStack(alignment: .trailing, spacing: 2) {
                Text(connection.remoteDisplay)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let geo = connection.remoteGeo, !geo.shortLabel.isEmpty {
                        Text(geo.shortLabel)
                            .font(.caption2)
                            .foregroundColor(.blue)
                            .lineLimit(1)
                    }
                    Text("\(connection.protocolType) • \(connection.state)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            // Live Rate & Data Volume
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
            .frame(width: 92, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }
}

private struct BadgePill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.18))
            .foregroundColor(color)
            .clipShape(Capsule())
    }
}

private struct ConnectionInspectorView: View {
    let connection: NetworkConnection
    let isBlocked: Bool
    let appRule: AppFirewallRule?
    let onBlockIP: () -> Void
    let onUnblockIP: () -> Void
    let onKillProcess: () -> Void
    let onAllowApp: () -> Void
    let onBlockApp: () -> Void
    let onRevealInFinder: () -> Void
    let onVirusTotalIP: () -> Void
    let onAbuseIPDB: () -> Void
    let onVirusTotalHash: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack {
                    Image(systemName: connection.threatLevel.icon)
                        .font(.title2)
                        .foregroundColor(connection.threatLevel.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(connection.processName)
                            .font(.headline)
                        Text("Threat Score: \(connection.threatScore)/100 (\(connection.threatLevel.rawValue))")
                            .font(.caption.bold())
                            .foregroundColor(connection.threatLevel.color)
                    }
                    Spacer()
                }

                // Quick Response Actions
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        if isBlocked {
                            Button(action: onUnblockIP) {
                                Label("Unblock IP", systemImage: "checkmark.circle")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button(action: onBlockIP) {
                                Label("Block IP", systemImage: "hand.raised.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                        }

                        Button(action: onKillProcess) {
                            Label("Kill Process", systemImage: "xmark.octagon")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                    }

                    HStack(spacing: 8) {
                        Button(action: onAllowApp) {
                            Label(appRule?.action == .allow ? "Allowed ✓" : "Allow App", systemImage: "checkmark.shield")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(appRule?.action == .allow ? .green : nil)

                        Button(action: onBlockApp) {
                            Label(appRule?.action == .block ? "Blocked ✓" : "Block App", systemImage: "nosign")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                    }

                    HStack(spacing: 8) {
                        Button(action: onRevealInFinder) {
                            Label("Finder", systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(action: onVirusTotalIP) {
                            Label("VT IP", systemImage: "safari")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(action: onAbuseIPDB) {
                            Label("AbuseIPDB", systemImage: "shield.lefthalf.filled")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Divider()

                // Threat Reasons
                VStack(alignment: .leading, spacing: 8) {
                    Text("Threat Analysis")
                        .font(.subheadline.bold())

                    if connection.threatReasons.isEmpty {
                        Label("No suspicious indicators detected.", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(.green)
                    } else {
                        ForEach(connection.threatReasons) { reason in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(reason.title)
                                        .font(.caption.bold())
                                    Spacer()
                                    if reason.points > 0 {
                                        Text("+\(reason.points)")
                                            .font(.caption2.monospaced().bold())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.orange.opacity(0.2))
                                            .foregroundColor(.orange)
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(reason.detail)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))
                        }
                    }
                }

                Divider()

                // Deep Process Forensics (EDR)
                if let forensics = connection.forensics {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Process Forensics (EDR)")
                            .font(.subheadline.bold())

                        DetailRow(label: "Parent Proc", value: "\(forensics.parentName) (PPID \(forensics.parentPID))")

                        if forensics.hasPersistence {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.purple)
                                Text("Boot Persistence: \(forensics.persistencePaths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", "))")
                                    .font(.caption2.bold())
                                    .foregroundColor(.purple)
                            }
                        }

                        if let hash = forensics.sha256 {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("Binary SHA-256")
                                        .font(.caption2.bold())
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Button("Check on VirusTotal") {
                                        onVirusTotalHash(hash)
                                    }
                                    .buttonStyle(.link)
                                    .font(.caption2)
                                }
                                Text(hash)
                                    .font(.system(size: 10, design: .monospaced))
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Command-Line Arguments")
                                .font(.caption2.bold())
                                .foregroundColor(.secondary)
                            Text(forensics.commandLine)
                                .font(.system(size: 10, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                        }
                    }

                    Divider()
                }

                // Technical Metadata
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connection Metadata")
                        .font(.subheadline.bold())

                    DetailRow(label: "PID / User", value: "\(connection.pid) (\(connection.user))")
                    DetailRow(label: "Signature", value: connection.signatureStatus.displayName)
                    DetailRow(label: "Remote IP", value: "\(connection.remoteIP):\(connection.remotePort)")
                    if let host = connection.remoteHostname {
                        DetailRow(label: "Hostname", value: host)
                    }
                    if let geo = connection.remoteGeo, !geo.shortLabel.isEmpty {
                        DetailRow(label: "GeoIP / ASN", value: "\(geo.country) • \(geo.org)")
                    }
                    DetailRow(label: "Protocol / State", value: "\(connection.protocolType) / \(connection.state)")
                    DetailRow(label: "Live Rate", value: "↑ \(connection.formattedOutRate) / ↓ \(connection.formattedInRate)")
                    DetailRow(label: "Total Volume", value: "↑ \(connection.formattedBytesOut) / ↓ \(connection.formattedBytesIn)")
                    DetailRow(label: "Reconnects", value: "\(connection.beaconCount) cycle(s)")

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Executable Path")
                            .font(.caption2.bold())
                            .foregroundColor(.secondary)
                        Text(connection.executablePath)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(14)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }
}

private struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
            Spacer()
        }
    }
}
