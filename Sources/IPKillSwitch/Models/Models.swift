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

enum KillSwitchMode: String, CaseIterable, Identifiable, Codable {
    case fullBlock = "Full Block"
    case strictVPNOnly = "Strict VPN-Only"

    var id: String { rawValue }

    var description: String {
        switch self {
        case .fullBlock:
            return "Blocks all outbound traffic except optional LAN and VPN server IP."
        case .strictVPNOnly:
            return "Allows outbound traffic ONLY through active VPN tunnel interfaces (utun/ipsec/wg) and blocks non-VPN leaks."
        }
    }
}

enum AppFirewallAction: String, CaseIterable, Identifiable, Codable {
    case allow = "Allow"
    case block = "Block"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .allow: return .green
        case .block: return .red
        }
    }
}

struct AppFirewallRule: Identifiable, Codable, Hashable {
    var id: String { processName }
    let processName: String
    var executablePath: String
    var action: AppFirewallAction
    var autoKillOnViolation: Bool
    let createdAt: Date

    init(processName: String, executablePath: String = "", action: AppFirewallAction, autoKillOnViolation: Bool = false, createdAt: Date = Date()) {
        self.processName = processName
        self.executablePath = executablePath
        self.action = action
        self.autoKillOnViolation = autoKillOnViolation
        self.createdAt = createdAt
    }
}

enum NetworkProfileType: String, CaseIterable, Identifiable, Codable {
    case homeTrusted = "Trusted / Home"
    case publicUntrusted = "Public / Untrusted Wi-Fi"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .homeTrusted: return .green
        case .publicUntrusted: return .orange
        }
    }

    var icon: String {
        switch self {
        case .homeTrusted: return "house.fill"
        case .publicUntrusted: return "wifi.exclamationmark"
        }
    }
}

struct ProcessForensicInfo: Equatable, Hashable {
    let parentPID: Int32
    let parentName: String
    let commandLine: String
    let sha256: String?
    let persistencePaths: [String]

    var hasPersistence: Bool { !persistencePaths.isEmpty }
}

struct IPGeoInfo: Equatable, Hashable {
    let ip: String
    let countryCode: String
    let country: String
    let org: String

    var shortLabel: String {
        if !countryCode.isEmpty && !org.isEmpty {
            return "\(countryCode) • \(org)"
        }
        return !countryCode.isEmpty ? countryCode : org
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
    var remoteGeo: IPGeoInfo?
    let state: String // ESTABLISHED, SYN_SENT, etc.
    let bytesOut: UInt64
    let bytesIn: UInt64
    let bytesOutPerSec: Double
    let bytesInPerSec: Double
    let signatureStatus: CodeSignatureStatus
    let forensics: ProcessForensicInfo?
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

    var formattedOutRate: String {
        Self.formatRate(bytesOutPerSec)
    }

    var formattedInRate: String {
        Self.formatRate(bytesInPerSec)
    }

    static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1 { return "0 B/s" }
        let formatted = ByteCountFormatter.string(fromByteCount: Int64(bytesPerSec), countStyle: .binary)
        return "\(formatted)/s"
    }

    var remoteDisplay: String {
        if let host = remoteHostname, !host.isEmpty, host != remoteIP {
            return "\(host) (\(remoteIP):\(remotePort))"
        }
        return "\(remoteIP):\(remotePort)"
    }
}

struct TrafficSample: Identifiable {
    let id = UUID()
    let timestamp: Date
    let uploadKBps: Double
    let downloadKBps: Double
}

struct LeakTestReport: Equatable {
    let testedAt: Date
    let ipv4Address: String?
    let ipv6Exposed: Bool
    let ipv6Address: String?
    let dnsServers: [String]
    let dnsLeakWarning: Bool
    let vpnActive: Bool
    let summary: String
}

struct ThreatFeedSource: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let url: String
    var enabled: Bool
    var lastSynced: Date?
    var entryCount: Int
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

struct VPNInterfaceInfo: Identifiable, Equatable {
    let id: String // interface name e.g. utun3
    let name: String
    let address: String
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
