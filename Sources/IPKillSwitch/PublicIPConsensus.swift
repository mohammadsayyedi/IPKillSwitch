import Foundation

/// Result of asking several independent "what is my IP" services.
enum ConsensusResult: Equatable, Sendable {
    /// No service answered.
    case unknown
    /// At least two services agree.
    case agreed(String)
    /// Only one service answered.
    case single(String)
    /// Two or more services answered with different addresses.
    case conflicting([String])

    /// The best single value to display.
    var displayValue: String? {
        switch self {
        case .unknown: return nil
        case .agreed(let ip), .single(let ip): return ip
        case .conflicting(let ips): return ips.first
        }
    }
}

enum PublicIPConsensus {
    /// Builds a consensus from the answers received so far. Answers are canonicalised
    /// first and invalid ones ignored. IPv6 answers are grouped by /64, because privacy
    /// addresses rotate inside the same prefix.
    static func resolve(_ answers: [String]) -> ConsensusResult {
        let valid = answers.compactMap { IPAddressTools.canonical($0) }
        guard !valid.isEmpty else { return .unknown }
        if valid.count == 1 { return .single(valid[0]) }

        var groups: [(representative: String, count: Int)] = []
        for ip in valid {
            if let idx = groups.firstIndex(where: { IPAddressTools.sameEndpoint($0.representative, ip) }) {
                groups[idx].count += 1
            } else {
                groups.append((ip, 1))
            }
        }
        if let best = groups.max(by: { $0.count < $1.count }), best.count >= 2 {
            return .agreed(best.representative)
        }
        return .conflicting(groups.map(\.representative))
    }

    /// True once the answers are decisive and the remaining requests can be cancelled.
    static func isDecisive(_ answers: [String]) -> Bool {
        if case .agreed = resolve(answers) { return true }
        return false
    }
}

/// What the kill switch should do with one public IPv4 observation while armed.
enum PublicIPVerdict: Equatable, Sendable {
    /// Same address as the baseline (or nothing to compare).
    case unchanged
    /// Services disagree; ask once more before deciding.
    case recheck
    /// A real change: fire the kill switch.
    case changed(String)
    /// Changed, but a verified Strict VPN-Only lock is routing through the tunnel,
    /// so the lookup itself could only leave through the VPN: the provider rotated
    /// its exit address. Adopt it as the new baseline instead of firing.
    case vpnExitRotated(String)

    /// Pure decision used by AppCoordinator (and tested in PublicIPConsensusTests).
    ///
    /// - baseline: the armed baseline IPv4 ("—" when unknown).
    /// - isRecheck: second look after a conflict; then any non-baseline answer fires.
    /// - tunnelEnforced: Strict VPN-Only lock verified active and egress on a locked tunnel.
    static func evaluate(baseline: String, observation: ConsensusResult, trusted: [String],
                         isRecheck: Bool, tunnelEnforced: Bool) -> PublicIPVerdict {
        guard IPAddressTools.family(of: baseline) == .v4 else { return .unchanged }
        func isChange(_ ip: String) -> Bool {
            !IPAddressTools.sameEndpoint(ip, baseline) && !IPAddressTools.isTrusted(ip, trusted: trusted)
        }
        let candidate: String?
        switch observation {
        case .unknown:
            return .unchanged
        case .agreed(let ip), .single(let ip):
            candidate = isChange(ip) ? ip : nil
        case .conflicting(let ips):
            guard let other = ips.first(where: isChange) else { return .unchanged }
            if !isRecheck && !tunnelEnforced { return .recheck }
            candidate = other
        }
        guard let ip = candidate else { return .unchanged }
        return tunnelEnforced ? .vpnExitRotated(ip) : .changed(ip)
    }
}
