import Foundation

// MARK: - Public IP consensus

/// Result of asking several independent "what is my IP" services.
public enum ConsensusResult: Equatable, Sendable {
    /// No service answered.
    case unknown
    /// At least two services agree.
    case agreed(String)
    /// Only one service answered.
    case single(String)
    /// Two or more services answered with different addresses.
    case conflicting([String])

    /// The best single value to display.
    public var displayValue: String? {
        switch self {
        case .unknown: return nil
        case .agreed(let ip), .single(let ip): return ip
        case .conflicting(let ips): return ips.first
        }
    }
}

public enum PublicIPConsensus {
    /// Builds a consensus from the answers received so far. Answers are canonicalised
    /// first and invalid ones ignored. IPv6 answers are grouped by /64, because privacy
    /// addresses rotate inside the same prefix.
    public static func resolve(_ answers: [String]) -> ConsensusResult {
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
    public static func isDecisive(_ answers: [String]) -> Bool {
        if case .agreed = resolve(answers) { return true }
        return false
    }
}

public struct PublicIPObservation: Equatable, Sendable {
    public var v4: ConsensusResult
    public var v6: ConsensusResult

    public init(v4: ConsensusResult, v6: ConsensusResult) {
        self.v4 = v4
        self.v6 = v6
    }
}

// MARK: - Trigger evaluation

public struct TriggerDecision: Equatable, Sendable {
    public var eventType: IPEventType
    public var reason: String
    public var previousPublicIP: String?

    public init(eventType: IPEventType, reason: String, previousPublicIP: String? = nil) {
        self.eventType = eventType
        self.reason = reason
        self.previousPublicIP = previousPublicIP
    }
}

public enum PublicCheckOutcome: Equatable, Sendable {
    case noChange
    /// Services disagree; ask again before deciding.
    case recheck
    case trigger(TriggerDecision)
}

/// Pure decision logic: given the locked baseline and a fresh observation, should
/// the kill switch fire? Kept free of I/O so every rule is unit-tested.
public enum TriggerEvaluator {

    /// Local signals that need no internet: Wi-Fi, physical network, VPN, IPv6 path.
    public static func evaluateLocal(baseline: NetworkSnapshot, current: NetworkSnapshot, settings: AppSettings) -> TriggerDecision? {
        let l = L10n(lang: settings.language)
        let currentSSIDTrusted = current.wifiSSID.map { settings.trustedWiFiSSIDs.contains($0) } ?? false

        // Wi-Fi: only compare when both names are actually known.
        if settings.triggerOnWiFiChange,
           let before = baseline.wifiSSID, let now = current.wifiSSID,
           before != now, !currentSSIDTrusted {
            return TriggerDecision(
                eventType: .wifiChanged,
                reason: l.t("تغییر شبکه Wi-Fi از «\(before)» به «\(now)»", "Wi-Fi changed from '\(before)' to '\(now)'")
            )
        }

        // Physical network identity: local IP, interface and gateway.
        if settings.triggerOnLocalIPChange, !currentSSIDTrusted {
            if let before = baseline.localIP, let now = current.localIP, before != now {
                return TriggerDecision(
                    eventType: .localIPChanged,
                    reason: l.t("تغییر IP داخلی از \(before) به \(now)", "Local IP changed from \(before) to \(now)")
                )
            }
            if let before = baseline.physicalInterface, let now = current.physicalInterface, before != now {
                return TriggerDecision(
                    eventType: .localIPChanged,
                    reason: l.t("تغییر اینترفیس شبکه از \(before) به \(now)", "Network interface changed from \(before) to \(now)")
                )
            }
            if let before = baseline.routerIP, let now = current.routerIP, before != now {
                return TriggerDecision(
                    eventType: .localIPChanged,
                    reason: l.t("تغییر روتر (Gateway) از \(before) به \(now)", "Gateway changed from \(before) to \(now)")
                )
            }
        }

        // VPN no longer carries the default route.
        if settings.triggerOnVPNDrop, baseline.vpnActive, !current.vpnActive {
            let tunnels = baseline.vpnInterfaces.isEmpty ? (baseline.activeTunnel ?? "") : baseline.vpnInterfaces.joined(separator: ", ")
            return TriggerDecision(
                eventType: .vpnDropped,
                reason: l.t("اتصال VPN قطع شد (\(tunnels))", "VPN connection dropped (\(tunnels))")
            )
        }

        // VPN still up for IPv4, but IPv6 now bypasses it. This is a leak, always fire.
        if baseline.vpnActive, !baseline.ipv6LeakSuspected, current.ipv6LeakSuspected {
            let via = current.egressInterfaceV6 ?? "?"
            return TriggerDecision(
                eventType: .ipv6Leak,
                reason: l.t("ترافیک IPv6 خارج از VPN از طریق \(via) می‌رود", "IPv6 traffic bypasses the VPN via \(via)")
            )
        }

        return nil
    }

    /// Public IP signals. `isRecheck` is true on the second look after a conflict:
    /// then any non-baseline answer fires (fail closed).
    ///
    /// `tunnelEnforced` is true when a verified VPN Lock is active and the kernel still
    /// routes through one of its tunnels. pf then only lets the lookup itself leave
    /// through the tunnel, so whatever address the services report is a VPN exit
    /// address: a change is the provider rotating exits (NordVPN does this on the same
    /// tunnel within minutes), not a leak, and must not fire the kill switch.
    public static func evaluatePublic(
        baseline: NetworkSnapshot,
        current: NetworkSnapshot,
        observation: PublicIPObservation,
        settings: AppSettings,
        isRecheck: Bool,
        tunnelEnforced: Bool = false
    ) -> PublicCheckOutcome {
        let l = L10n(lang: settings.language)
        let trusted = settings.trustedPublicIPs

        func changed(_ ip: String, from base: String) -> Bool {
            !IPAddressTools.sameEndpoint(ip, base) && !IPAddressTools.isTrusted(ip, trusted: trusted)
        }

        func decision(_ ip: String, from base: String) -> PublicCheckOutcome {
            .trigger(TriggerDecision(
                eventType: .publicIPChanged,
                reason: l.t("تغییر IP عمومی از \(base) به \(ip)", "Public IP changed from \(base) to \(ip)"),
                previousPublicIP: base
            ))
        }

        if settings.triggerOnPublicIPChange, !tunnelEnforced {
            // IPv4
            if let base = baseline.publicIPv4 {
                switch observation.v4 {
                case .agreed(let ip), .single(let ip):
                    if changed(ip, from: base) { return decision(ip, from: base) }
                case .conflicting(let ips):
                    if let other = ips.first(where: { changed($0, from: base) }) {
                        return isRecheck ? decision(other, from: base) : .recheck
                    }
                case .unknown:
                    break
                }
            }

            // IPv6 (compared by /64)
            if let base = baseline.publicIPv6 {
                switch observation.v6 {
                case .agreed(let ip), .single(let ip):
                    if changed(ip, from: base) { return decision(ip, from: base) }
                case .conflicting(let ips):
                    if let other = ips.first(where: { changed($0, from: base) }) {
                        return isRecheck ? decision(other, from: base) : .recheck
                    }
                case .unknown:
                    break
                }
            }
        }

        // IPv6 appeared while the VPN was up and it does not go through the tunnel.
        if baseline.vpnActive, baseline.publicIPv6 == nil,
           let ip = observation.v6.displayValue,
           !(current.egressInterfaceV6.map(IPAddressTools.isTunnelInterface) ?? false),
           !IPAddressTools.isTrusted(ip, trusted: trusted) {
            return .trigger(TriggerDecision(
                eventType: .ipv6Leak,
                reason: l.t("IP عمومی IPv6 خارج از VPN دیده شد: \(ip)", "Public IPv6 visible outside the VPN: \(ip)"),
                previousPublicIP: baseline.publicIPv4
            ))
        }

        return .noChange
    }
}
