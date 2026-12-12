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

struct GeoIPInfo: Equatable, Hashable, Codable {
    let ip: String
    let country: String
    let countryCode: String
    let city: String
    let isp: String
    let org: String
    let asn: String

    var flagEmoji: String {
        let code = countryCode.uppercased()
        guard code.count == 2 else { return "🌐" }
        let base: UInt32 = 127397
        var scalarView = String.UnicodeScalarView()
        for scalar in code.unicodeScalars {
            if let flagScalar = UnicodeScalar(base + scalar.value) {
                scalarView.append(flagScalar)
            }
        }
        return scalarView.isEmpty ? "🌐" : String(scalarView)
    }

    var shortSummary: String {
        let orgName = !org.isEmpty ? org : (!isp.isEmpty ? isp : country)
        return "\(flagEmoji) \(orgName)"
    }

    var locationLine: String {
        [city, country].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct PersistenceItem: Identifiable, Hashable, Codable {
    let id: String // plist path or crontab id
    let label: String
    let scope: PersistenceScope
    let plistPath: String
    let executablePath: String
    let arguments: [String]
    let runAtLoad: Bool
    let keepAlive: Bool
    let isDisabled: Bool
    let isSuspicious: Bool
    let suspicionReason: String?
}

enum PersistenceScope: String, Codable, CaseIterable {
    case userLaunchAgent = "User LaunchAgent"
    case globalLaunchAgent = "Global LaunchAgent"
    case systemLaunchDaemon = "System LaunchDaemon"
    case cronJob = "Cron Job"

    var color: Color {
        switch self {
        case .userLaunchAgent: return .blue
        case .globalLaunchAgent: return .purple
        case .systemLaunchDaemon: return .orange
        case .cronJob: return .pink
        }
    }
}

struct NetworkConnection: Identifiable, Hashable {
    let id: String // "\(pid)-\(protocolType)-\(remoteIP):\(remotePort)"
    let pid: Int32
    let processName: String
    let executablePath: String
    let binarySHA256: String?
    let user: String
    let protocolType: String // TCP / UDP
    let localEndpoint: String
    let remoteIP: String
    let remotePort: Int
    var remoteHostname: String?
    var geoIP: GeoIPInfo?
    let state: String // ESTABLISHED, SYN_SENT, etc.
    let bytesOut: UInt64
    let bytesIn: UInt64
    let signatureStatus: CodeSignatureStatus
    let persistenceItem: PersistenceItem?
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

struct VPNInterfaceInfo: Identifiable, Equatable {
    let id: String // interface name e.g. utun3
    let name: String
    let address: String
}

struct DNSLeakTestResult: Equatable {
    let timestamp: Date
    let systemDNSServers: [String]
    let resolverIP: String?
    let resolverOrg: String?
    let resolverCountry: String?
    let isLeakSuspected: Bool
    let summary: String
}

struct ThreatFeedSource: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let description: String
    let url: String
    var isEnabled: Bool
    var lastUpdated: Date?
    var entryCount: Int
    var lastError: String?

    static let defaults: [ThreatFeedSource] = [
        ThreatFeedSource(
            id: "feodo-tracker",
            name: "Feodo Tracker (abuse.ch)",
            description: "Active Botnet C2 servers (Emotet, Dridex, QakBot, Pikabot)",
            url: "https://feodotracker.abuse.ch/downloads/ipblocklist_recommended.txt",
            isEnabled: true,
            lastUpdated: nil,
            entryCount: 0,
            lastError: nil
        ),
        ThreatFeedSource(
            id: "spamhaus-drop",
            name: "Spamhaus DROP",
            description: "Don't Route Or Peer hijacked netblocks (CIDRs)",
            url: "https://www.spamhaus.org/drop/drop.txt",
            isEnabled: true,
            lastUpdated: nil,
            entryCount: 0,
            lastError: nil
        ),
        ThreatFeedSource(
            id: "emerging-threats",
            name: "Emerging Threats Compromised",
            description: "Known compromised hosts and malware C2 IPs",
            url: "https://rules.emergingthreats.net/blockrules/compromised-ips.txt",
            isEnabled: false,
            lastUpdated: nil,
            entryCount: 0,
            lastError: nil
        ),
        ThreatFeedSource(
            id: "cins-army",
            name: "CINS Army Badguys",
            description: "Sentinel threat intelligence bad actor IP list",
            url: "https://cinsscore.com/list/ci-badguys.txt",
            isEnabled: false,
            lastUpdated: nil,
            entryCount: 0,
            lastError: nil
        )
    ]
}

enum NetworkTrustLevel: String, Codable, CaseIterable, Identifiable {
    case trusted = "Trusted (Home / Office)"
    case untrusted = "Untrusted (Public Wi-Fi)"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .trusted: return .green
        case .untrusted: return .orange
        }
    }
}

struct NetworkProfile: Identifiable, Codable, Equatable {
    let id: UUID
    var ssid: String
    var trustLevel: NetworkTrustLevel
    var allowLAN: Bool
    var autoProtect: Bool
    var strictVPNOnly: Bool
    var blockIPv6Leaks: Bool

    init(
        id: UUID = UUID(),
        ssid: String,
        trustLevel: NetworkTrustLevel,
        allowLAN: Bool,
        autoProtect: Bool,
        strictVPNOnly: Bool,
        blockIPv6Leaks: Bool
    ) {
        self.id = id
        self.ssid = ssid
        self.trustLevel = trustLevel
        self.allowLAN = allowLAN
        self.autoProtect = autoProtect
        self.strictVPNOnly = strictVPNOnly
        self.blockIPv6Leaks = blockIPv6Leaks
    }
}

struct BandwidthSample: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let uploadBytesPerSec: Double
    let downloadBytesPerSec: Double
}

struct RulesBackupPayload: Codable {
    let version: Int
    let exportedAt: Date
    let blockedIPs: [String]
    let blockedDomains: [String]
    let trustedProcesses: [String]
    let threatFeedIPs: [String]
    let networkProfiles: [NetworkProfile]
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
    case persistence = "Persistence"
    case rules = "Rules & Feeds"
    case logs = "Security Logs"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .killSwitch: return "shield.lefthalf.filled"
        case .threatMonitor: return "radar"
        case .persistence: return "bolt.badge.clock"
        case .rules: return "list.bullet.rectangle.portrait"
        case .logs: return "doc.text.magnifyingglass"
        }
    }
}

enum ByteRateFormatter {
    static func format(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return String(format: "%.0f B/s", max(0, bytesPerSec))
        } else if bytesPerSec < 1024 * 1024 {
            return String(format: "%.1f KB/s", bytesPerSec / 1024)
        } else {
            return String(format: "%.2f MB/s", bytesPerSec / (1024 * 1024))
        }
    }
}
