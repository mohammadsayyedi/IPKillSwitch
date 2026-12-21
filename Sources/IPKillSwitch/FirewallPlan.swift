import Foundation

/// What the privileged helper (Resources/ipkillswitch-pf-helper.sh) should enforce.
/// Validation here mirrors the helper's own checks, so a bad plan is rejected
/// before the app asks for any privilege. See docs/TECHNICAL.md.
enum FirewallMode: String, Codable, Sendable {
    /// Everything blocked (optionally except LAN). Used when the kill switch fires.
    case block
    /// Only the VPN tunnel(s) and the VPN server(s) are reachable (Strict VPN-Only).
    case vpn
}

enum FirewallPlanError: Error, Equatable, LocalizedError {
    case invalidTunnel(String)
    case invalidEndpoint(String)
    case missingTunnel
    case unexpectedTargets
    case tooManyTunnels
    case tooManyEndpoints

    var errorDescription: String? {
        switch self {
        case .invalidTunnel(let t): return "Invalid tunnel interface: \(t)"
        case .invalidEndpoint(let e): return "Invalid VPN server address: \(e)"
        case .missingTunnel: return "Strict VPN-Only needs an active VPN tunnel interface."
        case .unexpectedTargets: return "Block mode takes no tunnels or VPN servers."
        case .tooManyTunnels: return "Too many tunnel interfaces (max \(FirewallLockPlan.maxTunnels))."
        case .tooManyEndpoints: return "Too many VPN server addresses (max \(FirewallLockPlan.maxEndpoints))."
        }
    }
}

struct FirewallLockPlan: Codable, Equatable, Sendable {
    static let maxTunnels = 8
    static let maxEndpoints = 32

    var mode: FirewallMode
    var allowLAN: Bool
    var blockIPv6: Bool
    var persist: Bool
    var tunnels: [String]
    var endpoints: [String]

    init(mode: FirewallMode, allowLAN: Bool, blockIPv6: Bool, persist: Bool, tunnels: [String] = [], endpoints: [String] = []) {
        self.mode = mode
        self.allowLAN = allowLAN
        self.blockIPv6 = blockIPv6
        self.persist = persist
        self.tunnels = Array(Set(tunnels)).sorted()
        self.endpoints = Array(Set(endpoints.map { IPAddressTools.canonical($0) ?? $0 })).sorted()
    }

    static func block(allowLAN: Bool, blockIPv6: Bool, persist: Bool) -> FirewallLockPlan {
        FirewallLockPlan(mode: .block, allowLAN: allowLAN, blockIPv6: blockIPv6, persist: persist)
    }

    func validate() throws {
        switch mode {
        case .block:
            if !tunnels.isEmpty || !endpoints.isEmpty { throw FirewallPlanError.unexpectedTargets }
        case .vpn:
            if tunnels.isEmpty { throw FirewallPlanError.missingTunnel }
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
    func helperArguments() throws -> [String] {
        try validate()
        var args = ["--mode", mode.rawValue]
        if allowLAN { args.append("--allow-lan") }
        if blockIPv6 { args.append("--block-ipv6") }
        if persist { args.append("--persist") }
        for t in tunnels { args += ["--tunnel", t] }
        for e in endpoints { args += ["--endpoint", e] }
        return args
    }
}

/// Parsed output of `helper status`.
struct HelperStatus: Equatable, Sendable {
    var helperVersion: Int?
    var pfEnabled: Bool
    var lockActive: Bool
    var mode: String
    var persist: Bool
    var anchors: [String]

    static func parse(_ output: String) -> HelperStatus? {
        var values: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            values[String(parts[0]).trimmingCharacters(in: .whitespaces)] = String(parts[1]).trimmingCharacters(in: .whitespaces)
        }
        guard values["active"] != nil else { return nil }
        return HelperStatus(
            helperVersion: values["helper_version"].flatMap(Int.init),
            pfEnabled: values["pf_enabled"] == "1",
            lockActive: values["active"] == "1",
            mode: values["mode"] ?? "none",
            persist: values["persist"] == "1",
            anchors: (values["anchors"] ?? "").split(separator: ",").map(String.init)
        )
    }
}

/// Feature anchors the helper manages. Their rules come from ServiceBlocker and
/// ThreatMonitor and are passed on stdin.
enum FeatureAnchor: String, Sendable {
    case blocker
    case threats
}
