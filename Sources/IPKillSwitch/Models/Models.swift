import Foundation
import SwiftUI

enum CodeSignatureStatus: Equatable, Hashable {
    case appleSigned
    case developerSigned(authority: String)
    case adHoc
    case unsigned
    case invalid
    case unknown

    var displayName: String {
        switch self {
        case .appleSigned: return "Apple Signed"
        case .developerSigned(let auth): return auth.isEmpty ? "Developer Signed" : auth
        case .adHoc: return "Ad-Hoc Signed"
        case .unsigned: return "Unsigned"
        case .invalid: return "Invalid Signature"
        case .unknown: return "Unknown"
        }
    }

    var isTrustedSignature: Bool {
        switch self {
        case .appleSigned, .developerSigned: return true
        default: return false
        }
    }

    var color: Color {
        switch self {
        case .appleSigned: return .green
        case .developerSigned: return .blue
        case .adHoc: return .orange
        case .unsigned, .invalid: return .red
        case .unknown: return .secondary
        }
    }
}

enum ThreatLevel: String, CaseIterable, Comparable, Codable {
    case safe = "Safe"
    case low = "Low"
    case suspicious = "Suspicious"
    case critical = "Critical"

    var rank: Int {
        switch self {
        case .safe: return 0
        case .low: return 1
        case .suspicious: return 2
        case .critical: return 3
        }
    }

    static func < (lhs: ThreatLevel, rhs: ThreatLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    var color: Color {
        switch self {
        case .safe: return .green
        case .low: return .blue
        case .suspicious: return .orange
        case .critical: return .red
        }
    }

    var icon: String {
        switch self {
        case .safe: return "checkmark.shield.fill"
        case .low: return "info.circle.fill"
        case .suspicious: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }
}

struct ThreatReason: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let detail: String
    let points: Int
}

struct NetworkConnection: Identifiable, Hashable {
    let id: String // "\(pid)-\(protocolType)-\(remoteIP):\(remotePort)"
    let pid: Int32
    let processName: String
    let executablePath: String
    let user: String
    let protocolType: String // TCP / UDP
    let localEndpoint: String
    let remoteIP: String
    let remotePort: Int
    var remoteHostname: String?
    let state: String // ESTABLISHED, SYN_SENT, etc.
    let bytesOut: UInt64
    let bytesIn: UInt64
    let signatureStatus: CodeSignatureStatus
    let threatScore: Int
    let threatLevel: ThreatLevel
    let threatReasons: [ThreatReason]
    let beaconCount: Int
    let lastSeen: Date

    var formattedBytesOut: String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesOut), countStyle: .binary)
    }

    var formattedBytesIn: String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesIn), countStyle: .binary)
    }

    var remoteDisplay: String {
        if let host = remoteHostname, !host.isEmpty, host != remoteIP {
            return "\(host) (\(remoteIP):\(remotePort))"
        }
        return "\(remoteIP):\(remotePort)"
    }
}

struct PublicIPInfo: Equatable {
    let ip: String
    let city: String
    let region: String
    let country: String
    let org: String

    var locationSummary: String {
        [city, region, country].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

public enum AppVersion {
    public static let current = "1.2.0"
    public static let build = "3"
}

public struct VPNInterfaceInfo: Identifiable, Equatable, Sendable {
    public let id: String // interface name e.g. utun3
    public let name: String
    public let address: String

    public init(id: String, name: String, address: String) {
        self.id = id
        self.name = name
        self.address = address
    }
}

enum LogSeverity: String, CaseIterable, Codable {
    case info = "Info"
    case warning = "Warning"
    case alert = "Alert"

    var color: Color {
        switch self {
        case .info: return .blue
        case .warning: return .orange
        case .alert: return .red
        }
    }

    var icon: String {
        switch self {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .alert: return "shield.slash.fill"
        }
    }
}

struct SecurityLogEntry: Identifiable, Codable {
    let id: UUID
    let timestamp: Date
    let severity: LogSeverity
    let category: String
    let message: String

    init(id: UUID = UUID(), timestamp: Date = Date(), severity: LogSeverity, category: String, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.severity = severity
        self.category = category
        self.message = message
    }
}

enum AppTab: String, CaseIterable, Identifiable {
    case killSwitch = "Kill Switch"
    case threatMonitor = "Threat Monitor"
    case rules = "Rules & Blocklist"
    case logs = "Security Logs"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .killSwitch: return "shield.lefthalf.filled"
        case .threatMonitor: return "radar"
        case .rules: return "list.bullet.rectangle.portrait"
        case .logs: return "doc.text.magnifyingglass"
        }
    }
}
