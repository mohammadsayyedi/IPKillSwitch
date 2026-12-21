import Foundation

/// One socket line from `netstat -anv`.
public struct SocketRecord: Equatable, Sendable {
    public var proto: String
    public var localAddress: String
    public var localPort: Int
    public var remoteAddress: String
    public var remotePort: Int
    public var state: String?
    public var processName: String
    public var pid: Int
}

/// A public address that a socket on the physical interface talks to. While a VPN
/// is up, almost nothing but the VPN client itself should do that.
public struct EndpointCandidate: Equatable, Hashable, Sendable {
    public var address: String
    public var port: Int
    public var proto: String
    public var processName: String
    public var looksLikeVPN: Bool
}

public enum NetstatParser {
    /// Process-name hints for common VPN and proxy-tunnel clients (case-insensitive substring).
    public static let vpnProcessHints = [
        "vpn", "wireguard", "openvpn", "tunnelblick", "wg-", "nesession", "neagent", "packettunnel",
        "networkextension", "racoon", "charon", "pppd", "openconnect", "tailscale", "v2ray", "xray",
        "sing-box", "singbox", "clash", "hiddify", "outline", "nekoray", "shadowsocks", "trojan", "mullvad",
        "proton", "nord", "surfshark", "expressvpn", "windscribe", "psiphon", "lantern"
    ]

    // proto recvq sendq local foreign [STATE] rx tx rhiwat shiwat process:pid flags...
    private static let lineRegex: NSRegularExpression = {
        let pattern = #"^(tcp4|tcp6|tcp46|udp4|udp6|udp46)\s+\d+\s+\d+\s+(\S+)\s+(\S+)\s+(?:([A-Z][A-Z_0-9]*)\s+)?\d+\s+\d+\s+\d+\s+\d+\s+(.+?):(\d+)\s+[0-9a-f]{5}\s"#
        // The pattern is a compile-time constant; failure here is a programming error.
        return try! NSRegularExpression(pattern: pattern)
    }()

    public static func parse(_ output: String) -> [SocketRecord] {
        var records: [SocketRecord] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let range = NSRange(line.startIndex..., in: line)
            guard let m = lineRegex.firstMatch(in: line, range: range) else { continue }
            func group(_ i: Int) -> String? {
                guard let r = Range(m.range(at: i), in: line) else { return nil }
                return String(line[r])
            }
            guard let proto = group(1),
                  let local = group(2).flatMap(splitAddress),
                  let remote = group(3).flatMap(splitAddress),
                  let process = group(5)?.trimmingCharacters(in: .whitespaces),
                  let pid = group(6).flatMap(Int.init) else { continue }
            records.append(SocketRecord(
                proto: proto,
                localAddress: local.address,
                localPort: local.port,
                remoteAddress: remote.address,
                remotePort: remote.port,
                state: group(4),
                processName: process,
                pid: pid
            ))
        }
        return records
    }

    /// "192.168.1.5.443" -> ("192.168.1.5", 443); "fe80::1%en0.5353" -> ("fe80::1", 5353).
    /// Wildcards ("*.*", "*.53") return nil.
    public static func splitAddress(_ token: String) -> (address: String, port: Int)? {
        guard let dot = token.lastIndex(of: ".") else { return nil }
        var address = String(token[..<dot])
        guard let port = Int(token[token.index(after: dot)...]) else { return nil }
        if let pct = address.firstIndex(of: "%") { address = String(address[..<pct]) }
        guard IPAddressTools.isValid(address) else { return nil }
        return (address, port)
    }

    /// Public remote addresses reached from the physical interface's own IPs.
    /// Sorted so that likely VPN clients come first.
    public static func endpointCandidates(records: [SocketRecord], physicalIPs: Set<String>) -> [EndpointCandidate] {
        var seen = Set<String>()
        var result: [EndpointCandidate] = []
        for r in records {
            guard physicalIPs.contains(r.localAddress),
                  !IPAddressTools.isPrivateOrLocal(r.remoteAddress),
                  IPAddressTools.isUsableEndpoint(r.remoteAddress),
                  r.state != "LISTEN", r.state != "CLOSED", r.state != "TIME_WAIT" else { continue }
            guard !seen.contains(r.remoteAddress) else { continue }
            seen.insert(r.remoteAddress)
            let lower = r.processName.lowercased()
            result.append(EndpointCandidate(
                address: r.remoteAddress,
                port: r.remotePort,
                proto: r.proto,
                processName: r.processName,
                looksLikeVPN: vpnProcessHints.contains { lower.contains($0) }
            ))
        }
        return result.sorted { ($0.looksLikeVPN ? 0 : 1, $0.address) < ($1.looksLikeVPN ? 0 : 1, $1.address) }
    }
}
