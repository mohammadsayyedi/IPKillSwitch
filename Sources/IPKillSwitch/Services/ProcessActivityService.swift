import Foundation
import Darwin

struct RunningAppMetadata: Sendable {
    let localizedName: String
    let bundleIdentifier: String?
    let isRegularApp: Bool
}

actor ProcessActivityService {
    private var sparklineHistory: [Int32: [Double]] = [:]
    private var previousNodeIDs: [Int32: Set<String>] = [:]
    private var previousBytes: [Int32: (out: UInt64, inBytes: UInt64)] = [:]
    private var nodeHitCounts: [Int32: [String: Int]] = [:]

    /// Lists all running processes on macOS, enriched with GUI app metadata and live network activity.
    func fetchRunningProcesses(
        appMetadataByPID: [Int32: RunningAppMetadata],
        connections: [NetworkConnection]
    ) async -> [MonitoredProcess] {
        let psResult = await ShellRunner.run(
            "/bin/ps",
            arguments: ["-axo", "pid=,ppid=,pcpu=,pmem=,user=,comm="],
            timeout: 4.0
        )
        guard psResult.exitCode == 0 else { return [] }

        // Group active network connections by PID
        var connCountByPID: [Int32: Int] = [:]
        var bytesOutByPID: [Int32: UInt64] = [:]
        var bytesInByPID: [Int32: UInt64] = [:]
        var maxThreatByPID: [Int32: ThreatLevel] = [:]

        for conn in connections {
            connCountByPID[conn.pid, default: 0] += 1
            bytesOutByPID[conn.pid] = max(bytesOutByPID[conn.pid] ?? 0, conn.bytesOut)
            bytesInByPID[conn.pid] = max(bytesInByPID[conn.pid] ?? 0, conn.bytesIn)
            let prev = maxThreatByPID[conn.pid] ?? .safe
            if conn.threatLevel > prev {
                maxThreatByPID[conn.pid] = conn.threatLevel
            }
        }

        var processes: [MonitoredProcess] = []
        var activePIDs = Set<Int32>()

        for rawLine in psResult.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            // Parse first 5 whitespace-separated fields; the 6th (comm) may contain spaces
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
            let threat = maxThreatByPID[pid] ?? .safe

            // Update sparkline sample (combine CPU + network activity delta)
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

            let proc = MonitoredProcess(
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
                threatLevel: threat,
                sparkline: history
            )
            processes.append(proc)
        }

        // Prune dead PIDs from caches
        sparklineHistory = sparklineHistory.filter { activePIDs.contains($0.key) }

        // Sort: threats first, then active network processes, then GUI apps, then CPU usage
        return processes.sorted { lhs, rhs in
            if lhs.threatLevel != rhs.threatLevel {
                return lhs.threatLevel > rhs.threatLevel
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

    /// Deeply inspects a single process's live activity both on the Internet and inside macOS.
    func inspectProcess(
        process: MonitoredProcess,
        allProcesses: [MonitoredProcess],
        connections: [NetworkConnection],
        blockedIPs: Set<String>,
        killSwitchActive: Bool,
        includeSystemLibs: Bool
    ) async -> ProcessActivitySnapshot {
        let now = Date()
        let pid = process.pid
        let lsofResult = await ShellRunner.run(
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

        // 1. Process network connections from enriched NetworkMonitorService first (has DNS + Threat + Bytes)
        for conn in pidConnections {
            let isBlocked = blockedIPs.contains(conn.remoteIP) || killSwitchActive
            let isSuspicious = conn.threatLevel >= .suspicious
            let isPrivate = ThreatAnalyzer.isPrivateOrLocalIP(conn.remoteIP)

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

            let title = "\(conn.remoteIP):\(conn.remotePort)"
            let hostLabel = conn.remoteHostname.map { "\($0) • " } ?? ""
            let zone = isPrivate ? "LAN" : "Internet"
            let subtitle = "\(category.rawValue) (\(zone)) • \(hostLabel)\(process.name)"
            let detail = "\(conn.protocolType) \(conn.state) | Out: \(conn.formattedBytesOut) | In: \(conn.formattedBytesIn) | Threat: \(conn.threatLevel.rawValue) (\(conn.threatScore))"

            nodesByID[nodeID] = ActivityTargetNode(
                id: nodeID,
                category: category,
                operation: op,
                title: title,
                subtitle: subtitle,
                pathOrDestination: conn.remoteDisplay,
                remoteIP: conn.remoteIP,
                remotePort: conn.remotePort,
                hostname: conn.remoteHostname,
                isInternet: true,
                timestamp: now,
                eventCount: hits[nodeID] ?? 1,
                isBlocked: isBlocked,
                isSuspicious: isSuspicious,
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

            // Emit DNS event if hostname is resolved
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

        // 2. Parse lsof items for any remaining sockets, local files, and IPC
        var pipeCount = 0
        for item in rawItems {
            let typeUpper = item.type.uppercased()
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            // Network sockets (e.g. LISTEN or sockets not in NetworkMonitorService)
            if typeUpper == "IPV4" || typeUpper == "IPV6" {
                let proto = item.proto.isEmpty ? "TCP" : item.proto.uppercased()
                if name.contains("->") {
                    let parts = name.components(separatedBy: "->")
                    if parts.count == 2, let (rIP, rPort) = parseHostPort(parts[1]) {
                        let key = "\(proto)-\(rIP):\(rPort)"
                        if connByEndpoint[key] != nil {
                            continue // Already added from enriched connections
                        }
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
                            isInternet: true,
                            timestamp: now,
                            eventCount: hits[nodeID] ?? 1,
                            isBlocked: isBlocked,
                            isSuspicious: false,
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
                        isInternet: true,
                        timestamp: now,
                        eventCount: hits[nodeID] ?? 1,
                        isBlocked: false,
                        isSuspicious: false,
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

            // Unix domain sockets (IPC)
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
                    isInternet: false,
                    timestamp: now,
                    eventCount: hits[nodeID] ?? 1,
                    isBlocked: false,
                    isSuspicious: false,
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

            // Anonymous pipes
            if typeUpper == "PIPE" {
                pipeCount += 1
                continue
            }

            // Regular Files & Directories
            if typeUpper == "REG" || typeUpper == "VREG" || typeUpper == "DIR" || typeUpper == "VDIR" {
                guard name.hasPrefix("/") else { continue }

                // Skip noisy system frameworks / shared libraries unless toggled on
                if !includeSystemLibs && isNoisySystemPath(name, fd: item.fd) {
                    continue
                }

                let op = operationForAccess(access: item.access, fd: item.fd)
                let nodeID = "file-\(op.rawValue)-\(name)"
                if nodesByID[nodeID] != nil { continue }
                hits[nodeID, default: 0] += 1

                nodesByID[nodeID] = ActivityTargetNode(
                    id: nodeID,
                    category: .files,
                    operation: op,
                    title: shortenedPath(name),
                    subtitle: "Files • \(process.name)",
                    pathOrDestination: name,
                    remoteIP: nil,
                    remotePort: nil,
                    hostname: nil,
                    isInternet: false,
                    timestamp: now,
                    eventCount: hits[nodeID] ?? 1,
                    isBlocked: false,
                    isSuspicious: false,
                    bytesOut: 0,
                    bytesIn: 0,
                    detail: "FD: \(item.fd) | Mode: \(op.rawValue) | Type: \(typeUpper)\n\(name)"
                )

                if isInitialSnapshot || !prevIDs.contains(nodeID) {
                    emittedEvents.append(ActivityEvent(
                        timestamp: now,
                        pid: pid,
                        processName: process.name,
                        category: .files,
                        operation: op,
                        pathOrDestination: name,
                        result: "Observed",
                        detail: "FD \(item.fd) (\(typeUpper))",
                        targetNodeID: nodeID,
                        isInternet: false
                    ))
                }
            }
        }

        // Summarize anonymous pipes if any exist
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
                isInternet: false,
                timestamp: now,
                eventCount: hits[pipeID] ?? 1,
                isBlocked: false,
                isSuspicious: false,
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
                isInternet: false,
                timestamp: now,
                eventCount: hits[nodeID] ?? 1,
                isBlocked: false,
                isSuspicious: child.threatLevel >= .suspicious,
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

        // Persist node IDs and hit counts for next diff
        let newIDSet = Set(nodesByID.keys)
        previousNodeIDs[pid] = newIDSet
        nodeHitCounts[pid] = hits

        // Order nodes cleanly: Firewall -> Network -> Files (Write/RW first, then Read) -> System/IPC -> Child Processes
        let sortedNodes = nodesByID.values.sorted { lhs, rhs in
            let lRank = sortPriority(for: lhs)
            let rRank = sortPriority(for: rhs)
            if lRank != rRank { return lRank < rRank }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        let internetCount = sortedNodes.filter { $0.isInternet }.count
        let systemCount = sortedNodes.filter { !$0.isInternet }.count

        return ProcessActivitySnapshot(
            pid: pid,
            nodes: sortedNodes,
            events: emittedEvents,
            internetNodeCount: internetCount,
            systemNodeCount: systemCount,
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
        var fd = ""
        var access = ""
        var type = ""
        var proto = ""
        var name = ""
        var tcpState = ""

        func flush() {
            guard !name.isEmpty else { return }
            items.append(RawProcessLsofItem(
                fd: fd,
                access: access,
                type: type,
                proto: proto,
                name: name,
                tcpState: tcpState
            ))
        }

        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let prefix = line.first else { continue }
            let value = String(line.dropFirst())
            switch prefix {
            case "f":
                flush()
                fd = value
                access = ""
                type = ""
                proto = ""
                name = ""
                tcpState = ""
            case "a":
                access = value
            case "t":
                type = value
            case "P":
                proto = value
            case "n":
                name = value
            case "T":
                if value.hasPrefix("ST=") {
                    tcpState = String(value.dropFirst(3))
                }
            default:
                break
            }
        }
        flush()
        return items
    }

    private func operationForAccess(access: String, fd: String) -> ActivityOperation {
        let lower = access.lowercased()
        if lower.contains("u") {
            return .fileReadWrite
        } else if lower.contains("w") {
            return .fileWrite
        } else if lower.contains("r") {
            return .fileRead
        } else if fd == "txt" || fd == "cwd" {
            return .fileRead
        }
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
        case .firewallBlocked: return 0
        case .firewallAlert: return 1
        case .tcpTransfer: return 2
        case .udpTransfer: return 3
        case .listening: return 4
        case .dnsLookup: return 5
        case .fileWrite: return 6
        case .fileReadWrite: return 7
        case .fileRead: return 8
        case .fileOpen: return 9
        case .ipcSocket: return 10
        case .pipe: return 11
        case .childProcess: return 12
        }
    }

    private func splitLeadingFields(_ text: String, count: Int) -> [String] {
        var result: [String] = []
        var idx = text.startIndex
        while result.count < count && idx < text.endIndex {
            // Skip spaces
            while idx < text.endIndex && text[idx].isWhitespace {
                idx = text.index(after: idx)
            }
            guard idx < text.endIndex else { break }
            let start = idx
            while idx < text.endIndex && !text[idx].isWhitespace {
                idx = text.index(after: idx)
            }
            result.append(String(text[start..<idx]))
        }
        // Remainder is the final field (comm)
        while idx < text.endIndex && text[idx].isWhitespace {
            idx = text.index(after: idx)
        }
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
