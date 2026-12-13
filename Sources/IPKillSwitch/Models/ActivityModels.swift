import Foundation
import SwiftUI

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

    var isInternetCategory: Bool {
        switch self {
        case .network, .dns, .firewall: return true
        case .files, .system, .process, .all: return false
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
        case .firewallBlocked, .firewallAlert:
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
    let threatLevel: ThreatLevel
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
    let isInternet: Bool
    let timestamp: Date
    let eventCount: Int
    let isBlocked: Bool
    let isSuspicious: Bool
    let bytesOut: UInt64
    let bytesIn: UInt64
    let detail: String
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
    let internetNodeCount: Int
    let systemNodeCount: Int
    let childProcessCount: Int
    let capturedAt: Date
}
