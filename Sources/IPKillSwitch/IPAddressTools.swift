import Foundation
import Darwin

public enum IPFamily: String, Codable, Sendable {
    case v4
    case v6
}

/// Pure helpers for IP literals, CIDR matching and interface names.
public enum IPAddressTools {
    /// Interface name prefixes that are VPN / tunnel devices on macOS.
    public static let tunnelPrefixes = ["utun", "ipsec", "ppp", "tun", "tap", "wg"]

    public static func family(of address: String) -> IPFamily? {
        if parseV4(address) != nil { return .v4 }
        if parseV6(address) != nil { return .v6 }
        return nil
    }

    public static func isValid(_ address: String) -> Bool { family(of: address) != nil }

    /// True for "utun3", "ppp0", "ipsec1", "wg0"; false for "en0", "utun", "utunX".
    public static func isTunnelInterface(_ name: String) -> Bool {
        for prefix in tunnelPrefixes where name.hasPrefix(prefix) {
            let suffix = name.dropFirst(prefix.count)
            return !suffix.isEmpty && suffix.count <= 3 && suffix.allSatisfy(\.isASCII) && suffix.allSatisfy(\.isNumber)
        }
        return false
    }

    /// Canonical text form (lower-case, compressed IPv6), or nil if invalid.
    public static func canonical(_ address: String) -> String? {
        if var v4 = parseV4(address) {
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &v4, &buf, socklen_t(buf.count)) != nil else { return nil }
            return String(cString: buf)
        }
        if var v6 = parseV6(address) {
            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &v6, &buf, socklen_t(buf.count)) != nil else { return nil }
            return String(cString: buf)
        }
        return nil
    }

    /// First 64 bits of an IPv6 address as hex, e.g. "2a0104f8000000aa".
    /// IPv6 privacy extensions rotate the low 64 bits, so comparing full
    /// addresses would report a "change" every few hours on the same network.
    public static func ipv6Prefix64(_ address: String) -> String? {
        guard let bytes = v6Bytes(address) else { return nil }
        return bytes.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Same address for change-detection purposes (IPv6 compared by /64).
    public static func sameEndpoint(_ a: String, _ b: String) -> Bool {
        switch (family(of: a), family(of: b)) {
        case (.v4?, .v4?): return canonical(a) == canonical(b)
        case (.v6?, .v6?): return ipv6Prefix64(a) == ipv6Prefix64(b)
        default: return false
        }
    }

    /// Matches an address against an exact IP or a CIDR range ("10.0.0.0/8", "2a01::/32").
    /// A bare IPv6 entry matches the whole /64 of that address.
    public static func matches(_ address: String, pattern rawPattern: String) -> Bool {
        let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = pattern.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return false }
        let base = String(parts[0])

        if let addr = v4Bytes(address), let net = v4Bytes(base) {
            let prefix = parts.count == 2 ? Int(parts[1]) : 32
            guard let prefix, (0...32).contains(prefix) else { return false }
            return prefixEqual(addr, net, bits: prefix)
        }
        if let addr = v6Bytes(address), let net = v6Bytes(base) {
            let prefix = parts.count == 2 ? Int(parts[1]) : 64
            guard let prefix, (0...128).contains(prefix) else { return false }
            return prefixEqual(addr, net, bits: prefix)
        }
        return false
    }

    public static func isTrusted(_ address: String, trusted: [String]) -> Bool {
        trusted.contains { matches(address, pattern: $0) }
    }

    /// Private, loopback, link-local, CGNAT, multicast, ULA — never a public internet address.
    public static func isPrivateOrLocal(_ address: String) -> Bool {
        if let b = v4Bytes(address) {
            switch (b[0], b[1]) {
            case (10, _), (127, _), (0, _): return true
            case (172, 16...31): return true
            case (192, 168): return true
            case (169, 254): return true
            case (100, 64...127): return true
            default: return b[0] >= 224
            }
        }
        if let b = v6Bytes(address) {
            if b.allSatisfy({ $0 == 0 }) { return true }
            if b.dropLast().allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }
            if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return true }
            if (b[0] & 0xfe) == 0xfc { return true }
            if b[0] == 0xff { return true }
            return false
        }
        return false
    }

    /// Usable as a firewall endpoint: valid, not unspecified, not loopback.
    public static func isUsableEndpoint(_ address: String) -> Bool {
        guard let fam = family(of: address) else { return false }
        switch fam {
        case .v4:
            guard let b = v4Bytes(address) else { return false }
            return !(b == [0, 0, 0, 0]) && b[0] != 127
        case .v6:
            guard let b = v6Bytes(address) else { return false }
            let unspecified = b.allSatisfy { $0 == 0 }
            let loopback = b.dropLast().allSatisfy { $0 == 0 } && b[15] == 1
            return !unspecified && !loopback
        }
    }

    // MARK: - Private

    private static func parseV4(_ s: String) -> in_addr? {
        // inet_pton accepts only dotted-quad decimal; reject leading zeros explicitly
        // because other tools would read them as octal.
        let octets = s.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets.allSatisfy({ !$0.isEmpty && !($0.count > 1 && $0.hasPrefix("0")) }) else { return nil }
        var addr = in_addr()
        return s.withCString { inet_pton(AF_INET, $0, &addr) } == 1 ? addr : nil
    }

    private static func parseV6(_ s: String) -> in6_addr? {
        guard s.contains(":"), !s.contains("%") else { return nil }
        var addr = in6_addr()
        return s.withCString { inet_pton(AF_INET6, $0, &addr) } == 1 ? addr : nil
    }

    private static func v4Bytes(_ s: String) -> [UInt8]? {
        guard let a = parseV4(s) else { return nil }
        let raw = UInt32(bigEndian: a.s_addr)
        return [UInt8(raw >> 24), UInt8((raw >> 16) & 0xff), UInt8((raw >> 8) & 0xff), UInt8(raw & 0xff)]
    }

    private static func v6Bytes(_ s: String) -> [UInt8]? {
        guard var a = parseV6(s) else { return nil }
        return withUnsafeBytes(of: &a) { Array($0) }
    }

    private static func prefixEqual(_ a: [UInt8], _ b: [UInt8], bits: Int) -> Bool {
        guard a.count == b.count else { return false }
        var remaining = bits
        for i in 0..<a.count where remaining > 0 {
            let take = min(8, remaining)
            let mask: UInt8 = take == 8 ? 0xff : UInt8(truncatingIfNeeded: 0xff << (8 - take))
            if (a[i] & mask) != (b[i] & mask) { return false }
            remaining -= take
        }
        return true
    }
}
