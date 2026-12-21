import Foundation

public enum StoreLoadResult<T> {
    case missing
    case loaded(T)
    /// The file existed but could not be decoded. It was moved aside to `backup`
    /// so the next save cannot silently destroy it.
    case corrupt(backup: URL?)
}

/// JSON file storage with atomic writes and corrupt-file quarantine.
public struct JSONFileStore<T: Codable> {
    public let url: URL

    public init(url: URL) { self.url = url }

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public func load() -> StoreLoadResult<T> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            let data = try Data(contentsOf: url)
            return .loaded(try decoder.decode(T.self, from: data))
        } catch {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let backup = url.deletingPathExtension().appendingPathExtension("corrupt-\(stamp).json")
            do {
                try FileManager.default.moveItem(at: url, to: backup)
                return .corrupt(backup: backup)
            } catch {
                return .corrupt(backup: nil)
            }
        }
    }

    /// Writes to a temporary file and renames it over the target, so a crash or
    /// power loss leaves either the old or the new file, never a truncated one.
    public func save(_ value: T) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try encoder.encode(value)
        try data.write(to: url, options: [.atomic])
    }

    public func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Survives crashes and restarts so protection is never silently lost.
public struct PersistedProtectionState: Codable, Equatable, Sendable {
    public var state: ProtectionState
    public var mode: ProtectionMode
    public var baseline: NetworkSnapshot?
    /// The pf plan the helper was last asked to enforce, if any.
    public var activePlan: FirewallLockPlan?
    public var lastTriggerReason: String?
    public var firewallBlocked: Bool
    public var wifiTurnedOff: Bool
    public var updatedAt: Date

    public init(
        state: ProtectionState,
        mode: ProtectionMode,
        baseline: NetworkSnapshot?,
        activePlan: FirewallLockPlan?,
        lastTriggerReason: String?,
        firewallBlocked: Bool,
        wifiTurnedOff: Bool,
        updatedAt: Date = Date()
    ) {
        self.state = state
        self.mode = mode
        self.baseline = baseline
        self.activePlan = activePlan
        self.lastTriggerReason = lastTriggerReason
        self.firewallBlocked = firewallBlocked
        self.wifiTurnedOff = wifiTurnedOff
        self.updatedAt = updatedAt
    }
}

public enum ArchiveExporter {
    public static let csvHeader = "Timestamp,Event,PublicIP,PublicIPv6,PreviousPublicIP,LocalIP,WiFiSSID,Interface,VPN,ISP,Location,Triggered,Actions,Note"

    public static func csv(_ entries: [IPArchiveEntry]) -> String {
        let iso = ISO8601DateFormatter()
        var lines = [csvHeader]
        for item in entries {
            let fields: [String] = [
                iso.string(from: item.timestamp),
                item.eventType.rawValue,
                item.publicIP,
                item.publicIPv6 ?? "",
                item.previousPublicIP ?? "",
                item.localIP,
                item.wifiSSID,
                item.interfaceName,
                item.vpnActive ? "Yes" : "No",
                item.isp ?? "",
                item.location ?? "",
                item.killSwitchTriggered ? "Yes" : "No",
                item.actionsTaken.joined(separator: "; "),
                item.note ?? ""
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    /// RFC 4180 quoting plus a guard against spreadsheet formula injection
    /// (values starting with = + - @ are prefixed with a quote).
    public static func escape(_ value: String) -> String {
        var v = value
        if let first = v.first, "=+-@".contains(first), IPAddressTools.family(of: v) == nil {
            v = "'" + v
        }
        return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
