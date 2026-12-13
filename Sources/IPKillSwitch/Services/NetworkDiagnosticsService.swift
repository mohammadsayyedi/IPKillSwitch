import Foundation
import Darwin

enum NetworkDiagnosticsService {
    /// Reads cumulative RX/TX bytes across all active physical/tunnel non-loopback interfaces via `getifaddrs`.
    static func readInterfaceBytes() -> (rx: UInt64, tx: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }

        var totalRx: UInt64 = 0
        var totalTx: UInt64 = 0

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            // Count primary physical interfaces (en*, bridge*, pdp_ip*) to avoid double-counting utun + en0
            if isUp, !isLoopback,
               (name.hasPrefix("en") || name.hasPrefix("pdp_ip") || name.hasPrefix("bridge")),
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let dataPtr = current.pointee.ifa_data {
                let ifData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                totalRx &+= UInt64(ifData.ifi_ibytes)
                totalTx &+= UInt64(ifData.ifi_obytes)
            }

            ptr = current.pointee.ifa_next
        }

        return (totalRx, totalTx)
    }

    /// Formats bytes/sec into a compact human-readable speed string (e.g. "1.4 MB/s" or "420 KB/s").
    static func formatSpeed(_ bytesPerSec: Double, compact: Bool = false) -> String {
        let clamped = max(0, bytesPerSec)
        if clamped >= 1_048_576 {
            let val = clamped / 1_048_576
            return compact ? String(format: "%.1fM", val) : String(format: "%.2f MB/s", val)
        } else if clamped >= 1024 {
            let val = clamped / 1024
            return compact ? String(format: "%.0fK", val) : String(format: "%.0f KB/s", val)
        } else {
            return compact ? String(format: "%.0fB", clamped) : String(format: "%.0f B/s", clamped)
        }
    }

    /// Measures ICMP ping latency in milliseconds to Cloudflare (1.1.1.1) with fallback to Google (8.8.8.8).
    static func measurePingMs() async -> Double? {
        for host in ["1.1.1.1", "8.8.8.8"] {
            let res = await ShellRunner.run("/sbin/ping", arguments: ["-c", "1", "-t", "2", host], timeout: 3.0)
            if res.exitCode == 0 {
                // Parse "time=14.231 ms"
                if let range = res.stdout.range(of: "time=") {
                    let tail = res.stdout[range.upperBound...]
                    let numStr = tail.prefix { $0.isNumber || $0 == "." }
                    if let ms = Double(numStr) {
                        return ms
                    }
                }
            }
        }
        return nil
    }

    /// Inspects current macOS DNS resolvers and IPv6 exposure to detect potential VPN leaks.
    static func runLeakCheck() async -> LeakCheckReport {
        async let dnsTask = fetchDNSServers()
        async let ipv6PublicTask = fetchPublicIPv6()
        let localIPv6 = detectGlobalIPv6Addresses()

        let dnsServers = await dnsTask
        let publicIPv6 = await ipv6PublicTask

        return LeakCheckReport(
            dnsServers: dnsServers,
            localGlobalIPv6Addresses: localIPv6,
            publicIPv6Address: publicIPv6,
            checkedAt: Date()
        )
    }

    private static func fetchDNSServers() async -> [String] {
        let res = await ShellRunner.run("/usr/sbin/scutil", arguments: ["--dns"], timeout: 3.0)
        guard res.exitCode == 0 else { return [] }

        var servers: [String] = []
        var seen = Set<String>()
        for line in res.stdout.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("nameserver[") {
                if let colon = trimmed.firstIndex(of: ":") {
                    let ip = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if !ip.isEmpty, seen.insert(ip).inserted {
                        servers.append(ip)
                    }
                }
            }
        }
        return Array(servers.prefix(6))
    }

    private static func detectGlobalIPv6Addresses() -> [String] {
        var addresses: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp, !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET6) {
                var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostBuffer)
                    let lower = ip.lowercased()
                    // Exclude link-local (fe80::), loopback (::1), and unique local (fc/fd)
                    if !lower.hasPrefix("fe80:") && lower != "::1" && !lower.hasPrefix("fc") && !lower.hasPrefix("fd") {
                        let clean = ip.components(separatedBy: "%").first ?? ip
                        if !addresses.contains(clean) {
                            addresses.append(clean)
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return addresses
    }

    private static func fetchPublicIPv6() async -> String? {
        guard let url = URL(string: "https://api6.ipify.org?format=json") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.0
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ip = json["ip"] as? String,
           ip.contains(":") {
            return ip
        }
        return nil
    }
}
