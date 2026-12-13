import Foundation
import SwiftUI
import AppKit
import Darwin

// MARK: - Activity Trace Models

enum ActivityScope: String, CaseIterable, Identifiable {
    case all = "All"
    case internet = "Internet"
    case system = "System"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .all: return "point.3.connected.trianglepath.dotted"
        case .internet: return "globe"
        case .system: return "internaldrive"
        }
    }

    func title(l10n: L10n) -> String {
        switch self {
        case .all: return l10n.t("همه", "All")
        case .internet: return l10n.t("اینترنت", "Internet")
        case .system: return l10n.t("سیستم", "System")
        }
    }
}

enum ActivityCategory: String, CaseIterable, Identifiable, Codable {
    case all = "All"
    case firewall = "Firewall"
    case network = "Network"
    case dns = "DNS"
    case files = "Files"
    case system = "System"
    case process = "Process"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .all: return Color(red: 0.35, green: 0.65, blue: 0.98)
        case .firewall: return Color(red: 0.96, green: 0.38, blue: 0.38)
        case .network: return Color(red: 0.22, green: 0.74, blue: 0.97)
        case .dns: return Color(red: 0.65, green: 0.55, blue: 0.98)
        case .files: return Color(red: 0.96, green: 0.68, blue: 0.24)
        case .system: return Color(red: 0.34, green: 0.80, blue: 0.62)
        case .process: return Color(red: 0.52, green: 0.84, blue: 0.44)
        }
    }

    var icon: String {
        switch self {
        case .all: return "line.3.horizontal.decrease.circle"
        case .firewall: return "flame.fill"
        case .network: return "network"
        case .dns: return "globe.americas.fill"
        case .files: return "doc.text.fill"
        case .system: return "cpu"
        case .process: return "terminal.fill"
        }
    }
}

enum ActivityOperation: String, Codable, Hashable {
    case tcpTransfer = "TCP transfer"
    case udpTransfer = "UDP transfer"
    case listening = "Listen"
    case dnsLookup = "DNS resolve"
    case fileWrite = "Write"
    case fileRead = "Read"
    case fileReadWrite = "Read/Write"
    case fileOpen = "Open"
    case ipcSocket = "IPC socket"
    case pipe = "Pipe"
    case childProcess = "Child process"
    case firewallBlocked = "Blocked"
    case firewallAlert = "Threat alert"
    case sensitiveFileAccess = "Sensitive file"

    var category: ActivityCategory {
        switch self {
        case .tcpTransfer, .udpTransfer, .listening:
            return .network
        case .dnsLookup:
            return .dns
        case .fileWrite, .fileRead, .fileReadWrite, .fileOpen:
            return .files
        case .ipcSocket, .pipe:
            return .system
        case .childProcess:
            return .process
        case .firewallBlocked, .firewallAlert, .sensitiveFileAccess:
            return .firewall
        }
    }

    var color: Color {
        switch self {
        case .tcpTransfer, .udpTransfer:
            return Color(red: 0.22, green: 0.74, blue: 0.97)
        case .listening:
            return Color(red: 0.36, green: 0.62, blue: 0.96)
        case .dnsLookup:
            return Color(red: 0.65, green: 0.55, blue: 0.98)
        case .fileWrite:
            return Color(red: 0.96, green: 0.65, blue: 0.22)
        case .fileRead:
            return Color(red: 0.93, green: 0.78, blue: 0.32)
        case .fileReadWrite:
            return Color(red: 0.98, green: 0.55, blue: 0.28)
        case .fileOpen:
            return Color(red: 0.85, green: 0.70, blue: 0.36)
        case .ipcSocket, .pipe:
            return Color(red: 0.30, green: 0.80, blue: 0.64)
        case .childProcess:
            return Color(red: 0.50, green: 0.84, blue: 0.44)
        case .firewallBlocked, .firewallAlert:
            return Color(red: 0.96, green: 0.35, blue: 0.38)
        case .sensitiveFileAccess:
            return Color(red: 0.98, green: 0.26, blue: 0.54)
        }
    }

    var icon: String {
        switch self {
        case .tcpTransfer, .udpTransfer, .listening:
            return "globe"
        case .dnsLookup:
            return "magnifyingglass.circle"
        case .fileWrite, .fileRead, .fileReadWrite, .fileOpen:
            return "doc.fill"
        case .ipcSocket, .pipe:
            return "cable.connector"
        case .childProcess:
            return "arrow.triangle.branch"
        case .firewallBlocked, .firewallAlert:
            return "shield.slash.fill"
        case .sensitiveFileAccess:
            return "lock.trianglebadge.exclamationmark.fill"
        }
    }
}

struct MonitoredProcess: Identifiable, Hashable {
    var id: Int32 { pid }
    let pid: Int32
    let ppid: Int32
    let name: String
    let executablePath: String
    let bundleIdentifier: String?
    let user: String
    let cpuPercent: Double
    let memPercent: Double
    let isGUIApp: Bool
    let networkConnectionCount: Int
    let bytesOut: UInt64
    let bytesIn: UInt64
    let severity: ThreatSeverity
    let sparkline: [Double]

    var hasNetworkActivity: Bool {
        networkConnectionCount > 0 || bytesOut > 0 || bytesIn > 0
    }
}

struct ActivityTargetNode: Identifiable, Hashable {
    let id: String
    let category: ActivityCategory
    let operation: ActivityOperation
    let title: String
    let subtitle: String
    let pathOrDestination: String
    let remoteIP: String?
    let remotePort: Int?
    let hostname: String?
    let countryCode: String?
    let countryFlag: String?
    let isInternet: Bool
    let timestamp: Date
    let eventCount: Int
    let isBlocked: Bool
    let isSuspicious: Bool
    let isSensitive: Bool
    let sensitiveReason: String?
    let bytesOut: UInt64
    let bytesIn: UInt64
    let detail: String
}

struct ActivityTimelineFrame: Identifiable {
    let id = UUID()
    let timestamp: Date
    let nodes: [ActivityTargetNode]
    let internetCount: Int
    let systemCount: Int
    let sensitiveCount: Int
    let eventBurstCount: Int
}

struct ActivityEvent: Identifiable, Hashable {
    let id: UUID
    let timestamp: Date
    let pid: Int32
    let processName: String
    let category: ActivityCategory
    let operation: ActivityOperation
    let pathOrDestination: String
    let result: String
    let detail: String
    let targetNodeID: String
    let isInternet: Bool
    let remoteIP: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        pid: Int32,
        processName: String,
        category: ActivityCategory,
        operation: ActivityOperation,
        pathOrDestination: String,
        result: String,
        detail: String = "",
        targetNodeID: String,
        isInternet: Bool,
        remoteIP: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.pid = pid
        self.processName = processName
        self.category = category
        self.operation = operation
        self.pathOrDestination = pathOrDestination
        self.result = result
        self.detail = detail
        self.targetNodeID = targetNodeID
        self.isInternet = isInternet
        self.remoteIP = remoteIP
    }
}

struct ProcessActivitySnapshot {
    let pid: Int32
    let nodes: [ActivityTargetNode]
    let events: [ActivityEvent]
    let sensitiveMatches: [(path: String, categoryFA: String, categoryEN: String, severity: ThreatSeverity)]
    let internetNodeCount: Int
    let systemNodeCount: Int
    let childProcessCount: Int
    let capturedAt: Date
}

struct RunningAppMetadata: Sendable {
    let localizedName: String
    let bundleIdentifier: String?
    let isRegularApp: Bool
}

// MARK: - Process Activity Service (Actor)

actor ProcessActivityService {
    private var sparklineHistory: [Int32: [Double]] = [:]
    private var previousNodeIDs: [Int32: Set<String>] = [:]
    private var previousBytes: [Int32: (out: UInt64, inBytes: UInt64)] = [:]
    private var nodeHitCounts: [Int32: [String: Int]] = [:]

    func fetchRunningProcesses(
        appMetadataByPID: [Int32: RunningAppMetadata],
        connections: [OutboundConnectionRecord]
    ) async -> [MonitoredProcess] {
        let psResult = await ThreatScannerService.runCommand(
            "/bin/ps",
            arguments: ["-axo", "pid=,ppid=,pcpu=,pmem=,user=,comm="],
            timeout: 4.0
        )
        guard psResult.exitCode == 0 else { return [] }

        var connCountByPID: [Int32: Int] = [:]
        var bytesOutByPID: [Int32: UInt64] = [:]
        var bytesInByPID: [Int32: UInt64] = [:]
        var maxSeverityByPID: [Int32: ThreatSeverity] = [:]

        for conn in connections {
            connCountByPID[conn.pid, default: 0] += 1
            bytesOutByPID[conn.pid] = max(bytesOutByPID[conn.pid] ?? 0, conn.bytesOut)
            bytesInByPID[conn.pid] = max(bytesInByPID[conn.pid] ?? 0, conn.bytesIn)
            let prev = maxSeverityByPID[conn.pid] ?? .safe
            if conn.severity > prev {
                maxSeverityByPID[conn.pid] = conn.severity
            }
        }

        var processes: [MonitoredProcess] = []
        var activePIDs = Set<Int32>()

        for rawLine in psResult.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            let parts = splitLeadingFields(trimmed, count: 5)
            guard parts.count == 6,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]) else {
                continue
            }

            let cpu = Double(parts[2]) ?? 0.0
            let mem = Double(parts[3]) ?? 0.0
            let user = parts[4]
            let commPath = parts[5]

            activePIDs.insert(pid)

            let appMeta = appMetadataByPID[pid]
            let fallbackName = URL(fileURLWithPath: commPath).lastPathComponent
            let displayName: String
            if let metaName = appMeta?.localizedName, !metaName.isEmpty {
                displayName = metaName
            } else {
                displayName = fallbackName.isEmpty ? commPath : fallbackName
            }

            let netCount = connCountByPID[pid] ?? 0
            let bOut = bytesOutByPID[pid] ?? 0
            let bIn = bytesInByPID[pid] ?? 0
            let sev = maxSeverityByPID[pid] ?? .safe

            let prevB = previousBytes[pid]
            let byteDelta: Double
            if let prevB {
                let dOut = bOut >= prevB.out ? (bOut - prevB.out) : 0
                let dIn = bIn >= prevB.inBytes ? (bIn - prevB.inBytes) : 0
                byteDelta = Double(dOut + dIn)
            } else {
                byteDelta = 0
            }

            let normalizedSample = min(100.0, cpu * 1.4 + Double(netCount) * 8.0 + min(40.0, log10(byteDelta + 1.0) * 6.0))
            var history = sparklineHistory[pid] ?? Array(repeating: 0.0, count: 16)
            history.append(normalizedSample)
            if history.count > 20 {
                history.removeFirst(history.count - 20)
            }
            sparklineHistory[pid] = history

            processes.append(MonitoredProcess(
                pid: pid,
                ppid: ppid,
                name: displayName,
                executablePath: commPath,
                bundleIdentifier: appMeta?.bundleIdentifier,
                user: user,
                cpuPercent: cpu,
                memPercent: mem,
                isGUIApp: appMeta?.isRegularApp ?? false,
                networkConnectionCount: netCount,
                bytesOut: bOut,
                bytesIn: bIn,
                severity: sev,
                sparkline: history
            ))
        }

        sparklineHistory = sparklineHistory.filter { activePIDs.contains($0.key) }

        return processes.sorted { lhs, rhs in
            if lhs.severity != rhs.severity {
                return lhs.severity > rhs.severity
            }
            if lhs.networkConnectionCount != rhs.networkConnectionCount {
                return lhs.networkConnectionCount > rhs.networkConnectionCount
            }
            if lhs.isGUIApp != rhs.isGUIApp {
                return lhs.isGUIApp && !rhs.isGUIApp
            }
            if abs(lhs.cpuPercent - rhs.cpuPercent) > 0.5 {
                return lhs.cpuPercent > rhs.cpuPercent
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    func inspectProcess(
        process: MonitoredProcess,
        allProcesses: [MonitoredProcess],
        connections: [OutboundConnectionRecord],
        blockedIPs: Set<String>,
        killSwitchActive: Bool,
        includeSystemLibs: Bool
    ) async -> ProcessActivitySnapshot {
        let now = Date()
        let pid = process.pid
        let lsofResult = await ThreatScannerService.runCommand(
            "/usr/sbin/lsof",
            arguments: ["-p", "\(pid)", "-n", "-P", "-F", "fatnPT"],
            timeout: 4.5
        )

        let rawItems = parseProcessLsof(lsofResult.stdout)
        let pidConnections = connections.filter { $0.pid == pid }
        let connByEndpoint = Dictionary(
            pidConnections.map { ("\($0.protocolType)-\($0.remoteIP):\($0.remotePort)", $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var nodesByID: [String: ActivityTargetNode] = [:]
        var emittedEvents: [ActivityEvent] = []
        var sensitiveMatches: [(path: String, categoryFA: String, categoryEN: String, severity: ThreatSeverity)] = []
        let prevIDs = previousNodeIDs[pid] ?? []
        let isInitialSnapshot = prevIDs.isEmpty
        var hits = nodeHitCounts[pid] ?? [:]

        let prevTraffic = previousBytes[pid]
        let trafficIncreased: Bool
        if let prevTraffic {
            trafficIncreased = (process.bytesOut > prevTraffic.out) || (process.bytesIn > prevTraffic.inBytes)
        } else {
            trafficIncreased = false
        }
        previousBytes[pid] = (out: process.bytesOut, inBytes: process.bytesIn)

        // 1. Enriched outbound network connections (with DNS, GeoIP, bytes, threat score)
        for conn in pidConnections {
            let isBlocked = blockedIPs.contains(conn.remoteIP) || killSwitchActive
            let isSuspicious = conn.severity >= .suspicious
            let isPrivate = ThreatScannerService.isPrivateOrLocalIP(conn.remoteIP)

            let op: ActivityOperation
            let category: ActivityCategory
            if isBlocked {
                op = .firewallBlocked
                category = .firewall
            } else if isSuspicious {
                op = .firewallAlert
                category = .firewall
            } else if conn.protocolType.uppercased() == "UDP" {
                op = .udpTransfer
                category = .network
            } else {
                op = .tcpTransfer
                category = .network
            }

            let nodeID = "net-\(conn.protocolType)-\(conn.remoteIP):\(conn.remotePort)"
            hits[nodeID, default: 0] += 1

            let cc = conn.geoIP?.countryCode.uppercased()
            let flag = conn.geoIP.map { AppInfo.flagEmoji(for: $0.countryCode) }
            let geoSummary = conn.geoIP.map { "\($0.country)\($0.isp.isEmpty ? "" : " • \($0.isp)")" } ?? ""
            let hostLabel = conn.remoteHostname.map { "\($0) • " } ?? ""
            let zone = isPrivate ? "LAN" : "Internet"
            let subtitle = "\(category.rawValue) (\(zone)) • \(hostLabel)\(geoSummary.isEmpty ? process.name : geoSummary)"
            let detail = "\(conn.protocolType) \(conn.state) | Out: \(conn.formattedBytesOut) | In: \(conn.formattedBytesIn) | Score: \(conn.threatScore)"

            nodesByID[nodeID] = ActivityTargetNode(
                id: nodeID,
                category: category,
                operation: op,
                title: "\(conn.remoteIP):\(conn.remotePort)",
                subtitle: subtitle,
                pathOrDestination: conn.remoteDisplay,
                remoteIP: conn.remoteIP,
                remotePort: conn.remotePort,
                hostname: conn.remoteHostname,
                countryCode: cc,
                countryFlag: flag,
                isInternet: true,
                timestamp: now,
                eventCount: hits[nodeID] ?? 1,
                isBlocked: isBlocked,
                isSuspicious: isSuspicious,
                isSensitive: false,
                sensitiveReason: nil,
                bytesOut: conn.bytesOut,
                bytesIn: conn.bytesIn,
                detail: detail
            )

            let isNew = !prevIDs.contains(nodeID)
            if isInitialSnapshot || isNew || trafficIncreased {
                let resultText: String
                if isBlocked {
                    resultText = "Blocked"
                } else if isSuspicious {
                    resultText = "Suspicious (\(conn.threatScore))"
                } else {
                    resultText = conn.state.isEmpty ? "Observed" : conn.state.capitalized
                }

                emittedEvents.append(ActivityEvent(
                    timestamp: now,
                    pid: pid,
                    processName: process.name,
                    category: category,
                    operation: op,
                    pathOrDestination: conn.remoteDisplay,
                    result: resultText,
                    detail: detail,
                    targetNodeID: nodeID,
                    isInternet: true,
                    remoteIP: conn.remoteIP
                ))
            }

            if let host = conn.remoteHostname, !host.isEmpty, host != conn.remoteIP {
                let dnsID = "dns-\(host)"
                if isInitialSnapshot || !prevIDs.contains(dnsID) {
                    emittedEvents.append(ActivityEvent(
                        timestamp: now,
                        pid: pid,
                        processName: process.name,
                        category: .dns,
                        operation: .dnsLookup,
                        pathOrDestination: "\(host) → \(conn.remoteIP)",
                        result: "Resolved",
                        detail: "Reverse DNS for \(conn.remoteIP):\(conn.remotePort)",
                        targetNodeID: nodeID,
                        isInternet: true,
                        remoteIP: conn.remoteIP
                    ))
                }
            }
        }

        // 2. Remaining lsof items (sockets, local files, IPC)
        var pipeCount = 0
        for item in rawItems {
            let typeUpper = item.type.uppercased()
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            if typeUpper == "IPV4" || typeUpper == "IPV6" {
                let proto = item.proto.isEmpty ? "TCP" : item.proto.uppercased()
                if name.contains("->") {
                    let parts = name.components(separatedBy: "->")
                    if parts.count == 2, let (rIP, rPort) = parseHostPort(parts[1]) {
                        let key = "\(proto)-\(rIP):\(rPort)"
                        if connByEndpoint[key] != nil { continue }
                        let nodeID = "net-\(key)"
                        if nodesByID[nodeID] != nil { continue }
                        hits[nodeID, default: 0] += 1
                        let op: ActivityOperation = proto == "UDP" ? .udpTransfer : .tcpTransfer
                        let isBlocked = blockedIPs.contains(rIP) || killSwitchActive
                        let cat: ActivityCategory = isBlocked ? .firewall : .network

                        nodesByID[nodeID] = ActivityTargetNode(
                            id: nodeID,
                            category: cat,
                            operation: isBlocked ? .firewallBlocked : op,
                            title: "\(rIP):\(rPort)",
                            subtitle: "\(cat.rawValue) • \(process.name)",
                            pathOrDestination: "\(rIP):\(rPort)",
                            remoteIP: rIP,
                            remotePort: rPort,
                            hostname: nil,
                            countryCode: nil,
                            countryFlag: nil,
                            isInternet: true,
                            timestamp: now,
                            eventCount: hits[nodeID] ?? 1,
                            isBlocked: isBlocked,
                            isSuspicious: false,
                            isSensitive: false,
                            sensitiveReason: nil,
                            bytesOut: 0,
                            bytesIn: 0,
                            detail: "\(proto) \(item.tcpState.isEmpty ? "ACTIVE" : item.tcpState) (Local: \(parts[0]))"
                        )
                        if isInitialSnapshot || !prevIDs.contains(nodeID) {
                            emittedEvents.append(ActivityEvent(
                                timestamp: now,
                                pid: pid,
                                processName: process.name,
                                category: cat,
                                operation: isBlocked ? .firewallBlocked : op,
                                pathOrDestination: "\(rIP):\(rPort)",
                                result: isBlocked ? "Blocked" : (item.tcpState.isEmpty ? "Observed" : item.tcpState.capitalized),
                                detail: "Local: \(parts[0])",
                                targetNodeID: nodeID,
                                isInternet: true,
                                remoteIP: rIP
                            ))
                        }
                    }
                } else if item.tcpState == "LISTEN" || name.contains(":") {
                    let nodeID = "listen-\(proto)-\(name)"
                    if nodesByID[nodeID] != nil { continue }
                    hits[nodeID, default: 0] += 1
                    nodesByID[nodeID] = ActivityTargetNode(
                        id: nodeID,
                        category: .network,
                        operation: .listening,
                        title: name,
                        subtitle: "Listening (\(proto)) • \(process.name)",
                        pathOrDestination: name,
                        remoteIP: nil,
                        remotePort: nil,
                        hostname: nil,
                        countryCode: nil,
                        countryFlag: nil,
                        isInternet: true,
                        timestamp: now,
                        eventCount: hits[nodeID] ?? 1,
                        isBlocked: false,
                        isSuspicious: false,
                        isSensitive: false,
                        sensitiveReason: nil,
                        bytesOut: 0,
                        bytesIn: 0,
                        detail: "\(proto) Listener on \(name)"
                    )
                    if isInitialSnapshot || !prevIDs.contains(nodeID) {
                        emittedEvents.append(ActivityEvent(
                            timestamp: now,
                            pid: pid,
                            processName: process.name,
                            category: .network,
                            operation: .listening,
                            pathOrDestination: name,
                            result: "Listening",
                            detail: "\(proto) socket bound to \(name)",
                            targetNodeID: nodeID,
                            isInternet: true
                        ))
                    }
                }
                continue
            }

            if typeUpper == "UNIX" {
                guard name.hasPrefix("/") else { continue }
                let nodeID = "ipc-\(name)"
                if nodesByID[nodeID] != nil { continue }
                hits[nodeID, default: 0] += 1
                nodesByID[nodeID] = ActivityTargetNode(
                    id: nodeID,
                    category: .system,
                    operation: .ipcSocket,
                    title: shortenedPath(name),
                    subtitle: "IPC Socket • \(process.name)",
                    pathOrDestination: name,
                    remoteIP: nil,
                    remotePort: nil,
                    hostname: nil,
                    countryCode: nil,
                    countryFlag: nil,
                    isInternet: false,
                    timestamp: now,
                    eventCount: hits[nodeID] ?? 1,
                    isBlocked: false,
                    isSuspicious: false,
                    isSensitive: false,
                    sensitiveReason: nil,
                    bytesOut: 0,
                    bytesIn: 0,
                    detail: "Unix Domain Socket (FD: \(item.fd)) • \(name)"
                )
                if isInitialSnapshot || !prevIDs.contains(nodeID) {
                    emittedEvents.append(ActivityEvent(
                        timestamp: now,
                        pid: pid,
                        processName: process.name,
                        category: .system,
                        operation: .ipcSocket,
                        pathOrDestination: name,
                        result: "Observed",
                        detail: "Unix IPC Socket (FD \(item.fd))",
                        targetNodeID: nodeID,
                        isInternet: false
                    ))
                }
                continue
            }

            if typeUpper == "PIPE" {
                pipeCount += 1
                continue
            }

            if typeUpper == "REG" || typeUpper == "VREG" || typeUpper == "DIR" || typeUpper == "VDIR" {
                guard name.hasPrefix("/") else { continue }
                if !includeSystemLibs && isNoisySystemPath(name, fd: item.fd) {
                    continue
                }

                let baseOp = operationForAccess(access: item.access, fd: item.fd)
                let sensitiveHit = SensitivePathGuard.check(path: name, processName: process.name)
                let op: ActivityOperation = sensitiveHit != nil ? .sensitiveFileAccess : baseOp
                let cat: ActivityCategory = sensitiveHit != nil ? .firewall : .files
                let nodeID = "file-\(op.rawValue)-\(name)"
                if nodesByID[nodeID] != nil { continue }
                hits[nodeID, default: 0] += 1

                if let hit = sensitiveHit {
                    sensitiveMatches.append((path: name, categoryFA: hit.categoryFA, categoryEN: hit.categoryEN, severity: hit.severity))
                }

                nodesByID[nodeID] = ActivityTargetNode(
                    id: nodeID,
                    category: cat,
                    operation: op,
                    title: shortenedPath(name),
                    subtitle: sensitiveHit != nil ? "⚠️ \(sensitiveHit!.categoryEN) • \(process.name)" : "Files • \(process.name)",
                    pathOrDestination: name,
                    remoteIP: nil,
                    remotePort: nil,
                    hostname: nil,
                    countryCode: nil,
                    countryFlag: nil,
                    isInternet: false,
                    timestamp: now,
                    eventCount: hits[nodeID] ?? 1,
                    isBlocked: false,
                    isSuspicious: sensitiveHit != nil,
                    isSensitive: sensitiveHit != nil,
                    sensitiveReason: sensitiveHit?.categoryEN,
                    bytesOut: 0,
                    bytesIn: 0,
                    detail: "FD: \(item.fd) | Mode: \(baseOp.rawValue) | Type: \(typeUpper)\n\(name)"
                )

                if isInitialSnapshot || !prevIDs.contains(nodeID) {
                    emittedEvents.append(ActivityEvent(
                        timestamp: now,
                        pid: pid,
                        processName: process.name,
                        category: cat,
                        operation: op,
                        pathOrDestination: name,
                        result: sensitiveHit != nil ? "Sensitive (\(sensitiveHit!.categoryEN))" : "Observed",
                        detail: "FD \(item.fd) (\(typeUpper))",
                        targetNodeID: nodeID,
                        isInternet: false
                    ))
                }
            }
        }

        if pipeCount > 0 {
            let pipeID = "ipc-pipes-\(pid)"
            hits[pipeID, default: 0] += 1
            nodesByID[pipeID] = ActivityTargetNode(
                id: pipeID,
                category: .system,
                operation: .pipe,
                title: "Anonymous IPC Pipes (\(pipeCount))",
                subtitle: "System IPC • \(process.name)",
                pathOrDestination: "\(pipeCount) active OS pipes",
                remoteIP: nil,
                remotePort: nil,
                hostname: nil,
                countryCode: nil,
                countryFlag: nil,
                isInternet: false,
                timestamp: now,
                eventCount: hits[pipeID] ?? 1,
                isBlocked: false,
                isSuspicious: false,
                isSensitive: false,
                sensitiveReason: nil,
                bytesOut: 0,
                bytesIn: 0,
                detail: "\(pipeCount) active inter-process communication pipe descriptors"
            )
            if isInitialSnapshot || !prevIDs.contains(pipeID) {
                emittedEvents.append(ActivityEvent(
                    timestamp: now,
                    pid: pid,
                    processName: process.name,
                    category: .system,
                    operation: .pipe,
                    pathOrDestination: "\(pipeCount) active OS pipes",
                    result: "Observed",
                    detail: "Inter-process communication pipes",
                    targetNodeID: pipeID,
                    isInternet: false
                ))
            }
        }

        // 3. Child processes spawned by this PID
        let children = allProcesses.filter { $0.ppid == pid && $0.pid != pid }
        for child in children {
            let nodeID = "child-\(child.pid)"
            hits[nodeID, default: 0] += 1
            nodesByID[nodeID] = ActivityTargetNode(
                id: nodeID,
                category: .process,
                operation: .childProcess,
                title: "\(child.name) (PID \(child.pid))",
                subtitle: "Child Process • CPU \(String(format: "%.1f%%", child.cpuPercent))",
                pathOrDestination: child.executablePath,
                remoteIP: nil,
                remotePort: nil,
                hostname: nil,
                countryCode: nil,
                countryFlag: nil,
                isInternet: false,
                timestamp: now,
                eventCount: hits[nodeID] ?? 1,
                isBlocked: false,
                isSuspicious: child.severity >= .suspicious,
                isSensitive: false,
                sensitiveReason: nil,
                bytesOut: child.bytesOut,
                bytesIn: child.bytesIn,
                detail: "Child PID \(child.pid) | Path: \(child.executablePath)"
            )
            if isInitialSnapshot || !prevIDs.contains(nodeID) {
                emittedEvents.append(ActivityEvent(
                    timestamp: now,
                    pid: pid,
                    processName: process.name,
                    category: .process,
                    operation: .childProcess,
                    pathOrDestination: "\(child.name) (PID \(child.pid)) — \(child.executablePath)",
                    result: "Running",
                    detail: "Spawned child process",
                    targetNodeID: nodeID,
                    isInternet: false
                ))
            }
        }

        previousNodeIDs[pid] = Set(nodesByID.keys)
        nodeHitCounts[pid] = hits

        let sortedNodes = nodesByID.values.sorted { lhs, rhs in
            let lRank = sortPriority(for: lhs)
            let rRank = sortPriority(for: rhs)
            if lRank != rRank { return lRank < rRank }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        return ProcessActivitySnapshot(
            pid: pid,
            nodes: sortedNodes,
            events: emittedEvents,
            sensitiveMatches: sensitiveMatches,
            internetNodeCount: sortedNodes.filter { $0.isInternet }.count,
            systemNodeCount: sortedNodes.filter { !$0.isInternet }.count,
            childProcessCount: children.count,
            capturedAt: now
        )
    }

    func resetHistory(for pid: Int32) {
        previousNodeIDs.removeValue(forKey: pid)
        nodeHitCounts.removeValue(forKey: pid)
    }

    // MARK: - Helpers

    private struct RawProcessLsofItem {
        let fd: String
        let access: String
        let type: String
        let proto: String
        let name: String
        let tcpState: String
    }

    private func parseProcessLsof(_ output: String) -> [RawProcessLsofItem] {
        var items: [RawProcessLsofItem] = []
        var fd = "", access = "", type = "", proto = "", name = "", tcpState = ""

        func flush() {
            guard !name.isEmpty else { return }
            items.append(RawProcessLsofItem(fd: fd, access: access, type: type, proto: proto, name: name, tcpState: tcpState))
        }

        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let prefix = line.first else { continue }
            let value = String(line.dropFirst())
            switch prefix {
            case "f":
                flush()
                fd = value; access = ""; type = ""; proto = ""; name = ""; tcpState = ""
            case "a": access = value
            case "t": type = value
            case "P": proto = value
            case "n": name = value
            case "T":
                if value.hasPrefix("ST=") {
                    tcpState = String(value.dropFirst(3))
                }
            default: break
            }
        }
        flush()
        return items
    }

    private func operationForAccess(access: String, fd: String) -> ActivityOperation {
        let lower = access.lowercased()
        if lower.contains("u") { return .fileReadWrite }
        if lower.contains("w") { return .fileWrite }
        if lower.contains("r") || fd == "txt" || fd == "cwd" { return .fileRead }
        return .fileOpen
    }

    private func isNoisySystemPath(_ path: String, fd: String) -> Bool {
        if fd == "txt" {
            if path.hasPrefix("/System/Library/") ||
                path.hasPrefix("/usr/lib/") ||
                path.hasPrefix("/Library/Apple/") ||
                path.hasPrefix("/private/var/db/dyld") ||
                path.hasSuffix(".dylib") ||
                path.hasSuffix(".framework") {
                return true
            }
        }
        if path == "/" ||
            path.hasPrefix("/System/Library/CoreServices/") ||
            path.hasPrefix("/System/Library/Fonts/") ||
            path.hasPrefix("/System/Library/Frameworks/") ||
            path.hasPrefix("/System/Library/PrivateFrameworks/") ||
            path.hasPrefix("/usr/share/icu/") ||
            path.hasPrefix("/dev/") {
            return true
        }
        return false
    }

    private func shortenedPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private func sortPriority(for node: ActivityTargetNode) -> Int {
        switch node.operation {
        case .sensitiveFileAccess: return 0
        case .firewallBlocked: return 1
        case .firewallAlert: return 2
        case .tcpTransfer: return 3
        case .udpTransfer: return 4
        case .listening: return 5
        case .dnsLookup: return 6
        case .fileWrite: return 7
        case .fileReadWrite: return 8
        case .fileRead: return 9
        case .fileOpen: return 10
        case .ipcSocket: return 11
        case .pipe: return 12
        case .childProcess: return 13
        }
    }

    private func splitLeadingFields(_ text: String, count: Int) -> [String] {
        var result: [String] = []
        var idx = text.startIndex
        while result.count < count && idx < text.endIndex {
            while idx < text.endIndex && text[idx].isWhitespace { idx = text.index(after: idx) }
            guard idx < text.endIndex else { break }
            let start = idx
            while idx < text.endIndex && !text[idx].isWhitespace { idx = text.index(after: idx) }
            result.append(String(text[start..<idx]))
        }
        while idx < text.endIndex && text[idx].isWhitespace { idx = text.index(after: idx) }
        if idx < text.endIndex {
            result.append(String(text[idx...]))
        }
        return result
    }

    private func parseHostPort(_ endpoint: String) -> (String, Int)? {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") {
            guard let closeIdx = trimmed.firstIndex(of: "]") else { return nil }
            let ip = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
            let afterBracket = trimmed[trimmed.index(after: closeIdx)...]
            guard afterBracket.hasPrefix(":"), let port = Int(afterBracket.dropFirst()) else { return nil }
            return (ip, port)
        } else {
            guard let colonIdx = trimmed.lastIndex(of: ":") else { return nil }
            let ip = String(trimmed[..<colonIdx])
            let portStr = String(trimmed[trimmed.index(after: colonIdx)...])
            guard let port = Int(portStr) else { return nil }
            return (ip, port)
        }
    }
}

// MARK: - MainActor Controller

@MainActor
final class ActivityTraceController: ObservableObject {
    @Published var processes: [MonitoredProcess] = []
    @Published var selectedPID: Int32? = nil
    @Published var targetNodes: [ActivityTargetNode] = []
    @Published var events: [ActivityEvent] = []

    @Published var processSearchText: String = ""
    @Published var onlyNetworkOrGUI: Bool = false
    @Published var scopeFilter: ActivityScope = .all
    @Published var categoryFilter: ActivityCategory = .all
    @Published var eventSearchText: String = ""
    @Published var includeSystemLibs: Bool = false {
        didSet {
            if let pid = selectedPID {
                Task {
                    await service.resetHistory(for: pid)
                    await refreshNow()
                }
            }
        }
    }
    @Published var isPaused: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var selectedNodeID: String? = nil
    @Published var lastUpdated: Date? = nil
    @Published var internetNodeCount: Int = 0
    @Published var systemNodeCount: Int = 0
    @Published var childProcessCount: Int = 0

    // Replay Timeline
    @Published var timelineFrames: [ActivityTimelineFrame] = []
    @Published var isReplaying: Bool = false
    @Published var replayIndex: Int = 0
    @Published var isReplayPlaying: Bool = false

    // View UI State (avoid @State macro for CLI swiftc compatibility)
    @Published var visualMode: ActivityVisualMode = .diagram
    @Published var showPerAppRulesSheet: Bool = false
    @Published var showBehavior24hSheet: Bool = false
    @Published var selectedGeoCountryCode: String? = nil

    private var replayTimer: Timer?

    private let service = ProcessActivityService()
    private var pollTimer: Timer?
    private var iconCache: [String: NSImage] = [:]
    private weak var coordinatorRef: AppCoordinator?

    var selectedProcess: MonitoredProcess? {
        guard let pid = selectedPID else { return nil }
        return processes.first(where: { $0.pid == pid })
    }

    var filteredProcesses: [MonitoredProcess] {
        processes.filter { proc in
            if onlyNetworkOrGUI && !proc.hasNetworkActivity && !proc.isGUIApp {
                return false
            }
            let query = processSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty {
                let matchesName = proc.name.localizedCaseInsensitiveContains(query)
                let matchesPID = "\(proc.pid)".contains(query)
                let matchesPath = proc.executablePath.localizedCaseInsensitiveContains(query)
                if !matchesName && !matchesPID && !matchesPath {
                    return false
                }
            }
            return true
        }
    }

    var activeNodes: [ActivityTargetNode] {
        if isReplaying, !timelineFrames.isEmpty {
            let clamped = min(max(0, replayIndex), timelineFrames.count - 1)
            return timelineFrames[clamped].nodes
        }
        return targetNodes
    }

    var currentReplayTimestamp: Date? {
        guard isReplaying, !timelineFrames.isEmpty else { return nil }
        let clamped = min(max(0, replayIndex), timelineFrames.count - 1)
        return timelineFrames[clamped].timestamp
    }

    var filteredNodes: [ActivityTargetNode] {
        let query = eventSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return activeNodes.filter { node in
            switch scopeFilter {
            case .all: break
            case .internet:
                if !node.isInternet { return false }
            case .system:
                if node.isInternet { return false }
            }

            if categoryFilter != .all {
                if categoryFilter == .dns {
                    if node.hostname == nil || node.hostname?.isEmpty == true {
                        return false
                    }
                } else if node.category != categoryFilter {
                    return false
                }
            }

            if !query.isEmpty {
                let matches = node.title.localizedCaseInsensitiveContains(query) ||
                    node.pathOrDestination.localizedCaseInsensitiveContains(query) ||
                    node.operation.rawValue.localizedCaseInsensitiveContains(query) ||
                    (node.hostname?.localizedCaseInsensitiveContains(query) ?? false)
                if !matches { return false }
            }
            return true
        }
    }

    var filteredEvents: [ActivityEvent] {
        let query = eventSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return events.filter { event in
            if let pid = selectedPID, event.pid != pid {
                return false
            }
            switch scopeFilter {
            case .all: break
            case .internet:
                if !event.isInternet { return false }
            case .system:
                if event.isInternet { return false }
            }
            if categoryFilter != .all && event.category != categoryFilter {
                return false
            }
            if !query.isEmpty {
                let matches = event.pathOrDestination.localizedCaseInsensitiveContains(query) ||
                    event.operation.rawValue.localizedCaseInsensitiveContains(query) ||
                    event.processName.localizedCaseInsensitiveContains(query) ||
                    event.result.localizedCaseInsensitiveContains(query)
                if !matches { return false }
            }
            return true
        }
    }

    var selectedNode: ActivityTargetNode? {
        guard let id = selectedNodeID else { return nil }
        return targetNodes.first(where: { $0.id == id })
    }

    func start(with coordinator: AppCoordinator) {
        self.coordinatorRef = coordinator
        pollTimer?.invalidate()
        Task { await refreshNow() }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPaused else { return }
                await self.refreshNow()
            }
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        stopReplayPlayback()
    }

    func toggleReplayMode() {
        if isReplaying {
            stopReplayPlayback()
            isReplaying = false
        } else {
            guard !timelineFrames.isEmpty else { return }
            isReplaying = true
            replayIndex = max(0, timelineFrames.count - 1)
        }
    }

    func toggleReplayPlayback() {
        if isReplayPlaying {
            stopReplayPlayback()
        } else {
            guard !timelineFrames.isEmpty else { return }
            if !isReplaying { isReplaying = true }
            if replayIndex >= timelineFrames.count - 1 {
                replayIndex = 0
            }
            isReplayPlaying = true
            replayTimer?.invalidate()
            replayTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.replayIndex + 1 < self.timelineFrames.count {
                        self.replayIndex += 1
                    } else {
                        self.stopReplayPlayback()
                    }
                }
            }
        }
    }

    func stopReplayPlayback() {
        replayTimer?.invalidate()
        replayTimer = nil
        isReplayPlaying = false
    }

    func selectProcess(_ pid: Int32) {
        guard selectedPID != pid else { return }
        stopReplayPlayback()
        isReplaying = false
        selectedPID = pid
        selectedNodeID = nil
        targetNodes = []
        timelineFrames = []
        replayIndex = 0
        Task {
            await service.resetHistory(for: pid)
            await inspectSelectedProcess()
        }
    }

    func clearEventsForSelected() {
        if let pid = selectedPID {
            events.removeAll { $0.pid == pid }
        } else {
            events.removeAll()
        }
    }

    func refreshNow() async {
        guard !isRefreshing, let coordinator = coordinatorRef else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        var metaByPID: [Int32: RunningAppMetadata] = [:]
        for app in NSWorkspace.shared.runningApplications {
            metaByPID[app.processIdentifier] = RunningAppMetadata(
                localizedName: app.localizedName ?? "",
                bundleIdentifier: app.bundleIdentifier,
                isRegularApp: app.activationPolicy == .regular
            )
        }

        let fetched = await service.fetchRunningProcesses(
            appMetadataByPID: metaByPID,
            connections: coordinator.threatMonitor.connections
        )
        self.processes = fetched

        // Keep Per-App Firewall, New-App Alerts & 24h Behavior profiles synced
        coordinator.securityV3.ingestConnections(coordinator.threatMonitor.connections, coordinator: coordinator)

        if let current = selectedPID, !fetched.contains(where: { $0.pid == current }) {
            selectedPID = nil
        }
        if selectedPID == nil, let first = fetched.first(where: { $0.hasNetworkActivity }) ?? fetched.first {
            selectedPID = first.pid
        }

        await inspectSelectedProcess()
    }

    func inspectSelectedProcess() async {
        guard let coordinator = coordinatorRef, let proc = selectedProcess else { return }
        let snapshot = await service.inspectProcess(
            process: proc,
            allProcesses: processes,
            connections: coordinator.threatMonitor.connections,
            blockedIPs: coordinator.threatMonitor.blockedIPs,
            killSwitchActive: coordinator.firewallCurrentlyBlocked,
            includeSystemLibs: includeSystemLibs
        )

        guard selectedPID == snapshot.pid else { return }

        targetNodes = snapshot.nodes
        internetNodeCount = snapshot.internetNodeCount
        systemNodeCount = snapshot.systemNodeCount
        childProcessCount = snapshot.childProcessCount
        lastUpdated = snapshot.capturedAt

        // Record Sensitive File Alerts into SecuritySuiteV3
        for match in snapshot.sensitiveMatches {
            coordinator.securityV3.recordSensitiveFileAccess(
                pid: proc.pid,
                processName: proc.name,
                path: match.path,
                categoryFA: match.categoryFA,
                categoryEN: match.categoryEN,
                severity: match.severity
            )
        }

        // Append frame to Replay Timeline buffer (up to 120 frames = ~5 min history)
        let frame = ActivityTimelineFrame(
            timestamp: snapshot.capturedAt,
            nodes: snapshot.nodes,
            internetCount: snapshot.internetNodeCount,
            systemCount: snapshot.systemNodeCount,
            sensitiveCount: snapshot.sensitiveMatches.count,
            eventBurstCount: max(1, snapshot.events.count)
        )
        timelineFrames.append(frame)
        if timelineFrames.count > 120 {
            timelineFrames.removeFirst(timelineFrames.count - 120)
            if isReplaying && replayIndex > 0 {
                replayIndex = max(0, replayIndex - 1)
            }
        }
        if !isReplaying {
            replayIndex = max(0, timelineFrames.count - 1)
        }

        if !snapshot.events.isEmpty {
            events.insert(contentsOf: snapshot.events.reversed(), at: 0)
            if events.count > 1500 {
                events.removeLast(events.count - 1500)
            }
        }
    }

    func icon(for process: MonitoredProcess) -> NSImage {
        let key = process.executablePath
        if let cached = iconCache[key] { return cached }
        var iconPath = key
        if let appRange = key.range(of: ".app/") {
            iconPath = String(key[..<appRange.upperBound].dropLast())
        }
        let img: NSImage
        if FileManager.default.fileExists(atPath: iconPath) {
            img = NSWorkspace.shared.icon(forFile: iconPath)
        } else {
            img = NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: nil) ?? NSImage()
        }
        iconCache[key] = img
        return img
    }

    func exportCurrentEventsText() -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        var lines: [String] = [
            "Time\tProcess\tPID\tCategory\tOperation\tScope\tPath / Destination\tResult"
        ]
        for ev in filteredEvents {
            let scope = ev.isInternet ? "Internet" : "System"
            lines.append("\(df.string(from: ev.timestamp))\t\(ev.processName)\t\(ev.pid)\t\(ev.category.rawValue)\t\(ev.operation.rawValue)\t\(scope)\t\(ev.pathOrDestination)\t\(ev.result)")
        }
        return lines.joined(separator: "\n")
    }
}
