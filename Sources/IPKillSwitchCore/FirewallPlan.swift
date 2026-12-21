import Foundation

public enum FirewallMode: String, Codable, Sendable {
    /// Everything blocked (optionally except LAN). Used when the kill switch fires.
    case block
    /// Only the VPN tunnel and the VPN server are reachable. Used while armed in VPN Lock.
    case vpn
}

public enum FirewallPlanError: Error, Equatable, LocalizedError {
    case invalidTunnel(String)
    case invalidEndpoint(String)
    case missingEndpoint
    case unexpectedTargets
    case tooManyTunnels
    case tooManyEndpoints

    public var errorDescription: String? {
        switch self {
        case .invalidTunnel(let t): return "Invalid tunnel interface: \(t)"
        case .invalidEndpoint(let e): return "Invalid VPN server address: \(e)"
        case .missingEndpoint: return "VPN Lock needs at least one VPN server address."
        case .unexpectedTargets: return "Block mode takes no tunnels or endpoints."
        case .tooManyTunnels: return "Too many tunnel interfaces (max \(FirewallLockPlan.maxTunnels))."
        case .tooManyEndpoints: return "Too many VPN server addresses (max \(FirewallLockPlan.maxEndpoints))."
        }
    }
}

/// What the privileged helper should enforce. Validation here mirrors the
/// helper's own checks, so a bad plan is rejected before asking for privileges.
public struct FirewallLockPlan: Codable, Equatable, Sendable {
    public static let maxTunnels = 8
    public static let maxEndpoints = 32

    public var mode: FirewallMode
    public var allowLAN: Bool
    public var persist: Bool
    public var tunnels: [String]
    public var endpoints: [String]

    public init(mode: FirewallMode, allowLAN: Bool, persist: Bool, tunnels: [String] = [], endpoints: [String] = []) {
        self.mode = mode
        self.allowLAN = allowLAN
        self.persist = persist
        self.tunnels = Array(Set(tunnels)).sorted()
        self.endpoints = Array(Set(endpoints.compactMap { IPAddressTools.canonical($0) ?? $0 })).sorted()
    }

    public static func block(allowLAN: Bool, persist: Bool) -> FirewallLockPlan {
        FirewallLockPlan(mode: .block, allowLAN: allowLAN, persist: persist)
    }

    public func validate() throws {
        switch mode {
        case .block:
            if !tunnels.isEmpty || !endpoints.isEmpty { throw FirewallPlanError.unexpectedTargets }
        case .vpn:
            if endpoints.isEmpty { throw FirewallPlanError.missingEndpoint }
        }
        if tunnels.count > Self.maxTunnels { throw FirewallPlanError.tooManyTunnels }
        if endpoints.count > Self.maxEndpoints { throw FirewallPlanError.tooManyEndpoints }
        for t in tunnels where !IPAddressTools.isTunnelInterface(t) {
            throw FirewallPlanError.invalidTunnel(t)
        }
        for e in endpoints where !IPAddressTools.isUsableEndpoint(e) {
            throw FirewallPlanError.invalidEndpoint(e)
        }
    }

    /// Arguments for `helper lock ...` (without the verb).
    public func helperArguments() throws -> [String] {
        try validate()
        var args = ["--mode", mode.rawValue]
        if allowLAN { args.append("--allow-lan") }
        if persist { args.append("--persist") }
        for t in tunnels { args += ["--tunnel", t] }
        for e in endpoints { args += ["--endpoint", e] }
        return args
    }
}

/// Parsed output of `helper status`.
public struct HelperStatus: Equatable, Sendable {
    public var helperVersion: Int?
    public var pfEnabled: Bool
    public var lockActive: Bool
    public var mode: String
    public var persist: Bool

    public init(helperVersion: Int?, pfEnabled: Bool, lockActive: Bool, mode: String, persist: Bool) {
        self.helperVersion = helperVersion
        self.pfEnabled = pfEnabled
        self.lockActive = lockActive
        self.mode = mode
        self.persist = persist
    }

    public static func parse(_ output: String) -> HelperStatus? {
        var values: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            values[String(parts[0]).trimmingCharacters(in: .whitespaces)] = String(parts[1]).trimmingCharacters(in: .whitespaces)
        }
        guard values["active"] != nil else { return nil }
        return HelperStatus(
            helperVersion: values["helper_version"].flatMap(Int.init),
            pfEnabled: values["pf_enabled"] == "1",
            lockActive: values["active"] == "1",
            mode: values["mode"] ?? "none",
            persist: values["persist"] == "1"
        )
    }
}
