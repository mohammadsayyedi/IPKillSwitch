import Testing
@testable import IPKillSwitchCore

@Suite("IPAddressTools")
struct IPAddressToolsTests {
    @Test func detectsFamilies() {
        #expect(IPAddressTools.family(of: "1.2.3.4") == .v4)
        #expect(IPAddressTools.family(of: "2a01:4f8::1") == .v6)
        #expect(IPAddressTools.family(of: "example.com") == nil)
        #expect(IPAddressTools.family(of: "") == nil)
        #expect(IPAddressTools.family(of: "1.2.3") == nil)
        #expect(IPAddressTools.family(of: "256.1.1.1") == nil)
    }

    @Test func rejectsLeadingZeroOctets() {
        // "010" is octal (8) for some tools; it must never be accepted.
        #expect(IPAddressTools.family(of: "010.1.1.1") == nil)
        #expect(IPAddressTools.family(of: "10.01.1.1") == nil)
        #expect(IPAddressTools.family(of: "10.0.1.1") == .v4)
    }

    @Test func rejectsScopedAndGarbageIPv6() {
        #expect(IPAddressTools.family(of: "fe80::1%en0") == nil)
        #expect(IPAddressTools.family(of: "2a01:::1") == nil)
        #expect(IPAddressTools.family(of: "2a01::1::2") == nil)
    }

    @Test func canonicalisesIPv6() {
        #expect(IPAddressTools.canonical("2A01:04F8:0000:0000:0000:0000:0000:0001") == "2a01:4f8::1")
        #expect(IPAddressTools.canonical("1.2.3.4") == "1.2.3.4")
        #expect(IPAddressTools.canonical("nope") == nil)
    }

    @Test(arguments: [
        ("utun0", true), ("utun12", true), ("ppp0", true), ("ipsec3", true), ("wg0", true), ("tun1", true), ("tap2", true),
        ("en0", false), ("utun", false), ("utunX", false), ("utun1234", false), ("bridge0", false), ("awdl0", false), ("utun0;", false)
    ])
    func classifiesTunnelInterfaces(name: String, expected: Bool) {
        #expect(IPAddressTools.isTunnelInterface(name) == expected)
    }

    @Test func ipv6PrivacyRotationIsSameEndpoint() {
        // Same /64, different interface identifier: privacy extensions rotate these.
        #expect(IPAddressTools.sameEndpoint("2a01:4f8:10:20::aaaa", "2a01:4f8:10:20:1234:5678:9abc:def0"))
        #expect(!IPAddressTools.sameEndpoint("2a01:4f8:10:20::1", "2a01:4f8:10:21::1"))
        #expect(IPAddressTools.ipv6Prefix64("2a01:4f8:10:20::1") == "2a0104f800100020")
    }

    @Test func neverTreatsIPv4AndIPv6AsSameEndpoint() {
        #expect(!IPAddressTools.sameEndpoint("1.2.3.4", "::ffff:1.2.3.4"))
        #expect(!IPAddressTools.sameEndpoint("1.2.3.4", "2a01::1"))
    }

    @Test func matchesCIDRRanges() {
        #expect(IPAddressTools.matches("185.1.2.77", pattern: "185.1.2.0/24"))
        #expect(!IPAddressTools.matches("185.1.3.77", pattern: "185.1.2.0/24"))
        #expect(IPAddressTools.matches("10.9.8.7", pattern: "10.0.0.0/8"))
        #expect(IPAddressTools.matches("1.2.3.4", pattern: "1.2.3.4"))
        #expect(!IPAddressTools.matches("1.2.3.5", pattern: "1.2.3.4"))
        #expect(IPAddressTools.matches("1.2.3.4", pattern: " 1.2.3.4 "))
        #expect(IPAddressTools.matches("172.20.1.1", pattern: "172.16.0.0/12"))
        #expect(!IPAddressTools.matches("172.32.1.1", pattern: "172.16.0.0/12"))
        #expect(IPAddressTools.matches("2a01:4f8::99", pattern: "2a01:4f8::/32"))
        // A bare IPv6 entry trusts its /64.
        #expect(IPAddressTools.matches("2a01:4f8:1:2::99", pattern: "2a01:4f8:1:2::1"))
        #expect(!IPAddressTools.matches("2a01:4f8:1:3::99", pattern: "2a01:4f8:1:2::1"))
        // Malformed patterns never match.
        #expect(!IPAddressTools.matches("1.2.3.4", pattern: "1.2.3.0/33"))
        #expect(!IPAddressTools.matches("1.2.3.4", pattern: "1.2.3.0/x"))
        #expect(!IPAddressTools.matches("1.2.3.4", pattern: "1.2.3.0/24/1"))
        #expect(!IPAddressTools.matches("1.2.3.4", pattern: "2a01::/16"))
    }

    @Test func classifiesPrivateAddresses() {
        for ip in ["10.1.1.1", "172.16.0.1", "192.168.1.1", "127.0.0.1", "169.254.1.1", "100.92.167.142", "224.0.0.251",
                   "fe80::1", "fd00::1", "::1", "ff02::1"] {
            #expect(IPAddressTools.isPrivateOrLocal(ip), "\(ip) should be private/local")
        }
        for ip in ["8.8.8.8", "187.15.155.152", "172.32.0.1", "2a01:4f8::1"] {
            #expect(!IPAddressTools.isPrivateOrLocal(ip), "\(ip) should be public")
        }
    }

    @Test func usableEndpoints() {
        #expect(IPAddressTools.isUsableEndpoint("187.15.155.152"))
        #expect(IPAddressTools.isUsableEndpoint("2a01:4f8::1"))
        #expect(!IPAddressTools.isUsableEndpoint("0.0.0.0"))
        #expect(!IPAddressTools.isUsableEndpoint("127.0.0.1"))
        #expect(!IPAddressTools.isUsableEndpoint("::"))
        #expect(!IPAddressTools.isUsableEndpoint("::1"))
        #expect(!IPAddressTools.isUsableEndpoint("vpn.example.com"))
    }
}
