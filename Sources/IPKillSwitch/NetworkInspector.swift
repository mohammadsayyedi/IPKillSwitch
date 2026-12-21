import Foundation
import CoreWLAN
import SystemConfiguration
import Darwin
import IPKillSwitchCore

struct GeoIPInfo: Sendable {
    var isp: String
    var country: String
    var city: String
}

/// Reads the live network state from the kernel and SystemConfiguration.
/// Everything here is side-effect free; decisions are made in IPKillSwitchCore.
final class NetworkInspector: @unchecked Sendable {
    private let session: URLSession
    private var geoCache: [String: GeoIPInfo] = [:]
    private let lock = NSLock()
    private var cachedWiFiDevice: String?
    private var ssidFallbackCache: (key: String, ssid: String?, at: Date)?

    static let publicIPv4Endpoints = [
        "https://api4.ipify.org",
        "https://ipv4.icanhazip.com",
        "https://v4.ident.me"
    ]
    static let publicIPv6Endpoints = [
        "https://api6.ipify.org",
        "https://ipv6.icanhazip.com",
        "https://v6.ident.me"
    ]

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.5
        config.timeoutIntervalForResource = 3.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.httpAdditionalHeaders = ["User-Agent": "IPKillSwitch-macOS/1.2"]
        self.session = URLSession(configuration: config)
    }

    // MARK: - Local network

    /// Fills every local field of a snapshot. Public IP fields are left untouched.
    func inspectLocal(into base: NetworkSnapshot) -> NetworkSnapshot {
        var snap = base
        let addresses = interfaceAddresses()
        let services = serviceStates()
        let wifiDevice = detectWiFiDevice()

        snap.egressInterfaceV4 = egressInterface(family: AF_INET, probe: "1.1.1.1", addresses: addresses)
        snap.egressInterfaceV6 = egressInterface(family: AF_INET6, probe: "2606:4700:4700::1111", addresses: addresses)

        // Physical interface: the non-tunnel service that has a router.
        let globalPrimary = globalIPv4Value("PrimaryInterface")
        let physicalServices = services.filter { !IPAddressTools.isTunnelInterface($0.interface) && $0.router != nil }
        let physical = physicalServices.first(where: { $0.interface == globalPrimary })
            ?? physicalServices.first(where: { $0.interface == wifiDevice })
            ?? physicalServices.first
        snap.physicalInterface = physical?.interface
        snap.routerIP = physical?.router
        if let iface = physical?.interface {
            snap.localIP = addresses.v4[iface]?.first
        } else if let wifiDevice, let ip = addresses.v4[wifiDevice]?.first {
            snap.localIP = ip
            snap.physicalInterface = wifiDevice
        } else {
            snap.localIP = nil
        }

        // VPN tunnels: tunnel services that carry IPv4 or name a server, plus the egress
        // tunnel. macOS keeps several system utun devices (utun0-4, IPv6 link-local only)
        // that are not VPNs and are excluded here.
        var tunnels = Set(services.filter {
            IPAddressTools.isTunnelInterface($0.interface)
                && ($0.serverAddress != nil || $0.router != nil || !(addresses.v4[$0.interface] ?? []).isEmpty)
        }.map(\.interface))
        if let t = snap.activeTunnel { tunnels.insert(t) }
        snap.vpnInterfaces = tunnels.sorted()

        var servers: [String] = []
        for svc in services where IPAddressTools.isTunnelInterface(svc.interface) {
            if let server = svc.serverAddress { servers.append(contentsOf: resolve(server)) }
        }
        snap.vpnServerAddresses = Array(Set(servers.compactMap { IPAddressTools.canonical($0) })).sorted()

        // Wi-Fi
        snap.wifiDevice = wifiDevice
        if let wifiDevice {
            let iface = CWWiFiClient.shared().interface(withName: wifiDevice)
            let powerOn = iface?.powerOn()
            snap.wifiPowerOn = powerOn
            if powerOn == false {
                snap.wifiSSID = nil
            } else if let ssid = iface?.ssid(), !ssid.isEmpty {
                snap.wifiSSID = ssid
            } else {
                snap.wifiSSID = fallbackSSID(device: wifiDevice, cacheKey: "\(snap.routerIP ?? "-")|\(snap.localIP ?? "-")")
            }
        } else {
            snap.wifiPowerOn = nil
            snap.wifiSSID = nil
        }

        snap.timestamp = Date()
        return snap
    }

    func detectWiFiDevice() -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached = cachedWiFiDevice { return cached }
        if let name = CWWiFiClient.shared().interface()?.interfaceName, !name.isEmpty {
            cachedWiFiDevice = name
            return name
        }
        let output = ProcessRunner.run("/usr/sbin/networksetup", ["-listallhardwareports"]).stdout
        let lines = output.components(separatedBy: .newlines)
        for idx in lines.indices where lines[idx].contains("Wi-Fi") || lines[idx].contains("AirPort") {
            if idx + 1 < lines.count, lines[idx + 1].hasPrefix("Device:") {
                let dev = lines[idx + 1].replacingOccurrences(of: "Device:", with: "").trimmingCharacters(in: .whitespaces)
                if !dev.isEmpty {
                    cachedWiFiDevice = dev
                    return dev
                }
            }
        }
        return nil
    }

    /// Sockets on the physical interface that talk to public addresses (VPN server hints).
    func endpointCandidates(physicalIP: String?) -> [EndpointCandidate] {
        guard let physicalIP else { return [] }
        let tcp = ProcessRunner.run("/usr/sbin/netstat", ["-anv", "-p", "tcp"]).stdout
        let udp = ProcessRunner.run("/usr/sbin/netstat", ["-anv", "-p", "udp"]).stdout
        let records = NetstatParser.parse(tcp + "\n" + udp)
        return NetstatParser.endpointCandidates(records: records, physicalIPs: [physicalIP])
    }

    // MARK: - Public IP

    /// Queries all IPv4 and IPv6 services in parallel. Returns early once two
    /// services agree; otherwise waits for all of them (bounded by the timeout).
    /// IPv6 services are skipped when the kernel has no IPv6 route at all: they could
    /// only time out, and waiting for them would delay every check by seconds.
    func fetchPublicIPs(includeIPv6: Bool = true) async -> PublicIPObservation {
        async let v4 = consensus(urls: Self.publicIPv4Endpoints, family: .v4)
        if !includeIPv6 {
            return await PublicIPObservation(v4: v4, v6: .unknown)
        }
        async let v6 = consensus(urls: Self.publicIPv6Endpoints, family: .v6)
        return await PublicIPObservation(v4: v4, v6: v6)
    }

    private func consensus(urls: [String], family: IPFamily) async -> ConsensusResult {
        let session = self.session
        return await withTaskGroup(of: String?.self) { group in
            for urlString in urls {
                group.addTask {
                    guard let url = URL(string: urlString) else { return nil }
                    do {
                        let (data, response) = try await session.data(from: url)
                        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                              let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                              IPAddressTools.family(of: raw) == family else { return nil }
                        return raw
                    } catch {
                        return nil
                    }
                }
            }
            var answers: [String] = []
            for await answer in group {
                if let answer { answers.append(answer) }
                if PublicIPConsensus.isDecisive(answers) {
                    group.cancelAll()
                    break
                }
            }
            return PublicIPConsensus.resolve(answers)
        }
    }

    func fetchGeoInfo(for ip: String) async -> GeoIPInfo? {
        guard IPAddressTools.isValid(ip) else { return nil }
        if let cached = cachedGeo(ip) { return cached }

        guard let url = URL(string: "https://ipwho.is/\(ip)") else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            let conn = json["connection"] as? [String: Any]
            let info = GeoIPInfo(
                isp: (conn?["isp"] as? String) ?? (conn?["org"] as? String) ?? "",
                country: json["country"] as? String ?? "",
                city: json["city"] as? String ?? ""
            )
            storeGeo(info, for: ip)
            return info
        } catch {
            return nil
        }
    }

    // MARK: - Private helpers

    private func cachedGeo(_ ip: String) -> GeoIPInfo? {
        lock.lock(); defer { lock.unlock() }
        return geoCache[ip]
    }

    private func storeGeo(_ info: GeoIPInfo, for ip: String) {
        lock.lock(); defer { lock.unlock() }
        geoCache[ip] = info
    }

    private struct ServiceState {
        var interface: String
        var router: String?
        var serverAddress: String?
    }

    private struct InterfaceAddresses {
        var v4: [String: [String]] = [:]
        var v6: [String: [String]] = [:]

        func interface(owning ip: String) -> String? {
            for (name, ips) in v4 where ips.contains(ip) { return name }
            for (name, ips) in v6 where ips.contains(ip) { return name }
            return nil
        }
    }

    private func interfaceAddresses() -> InterfaceAddresses {
        var result = InterfaceAddresses()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0, let addr = current.pointee.ifa_addr else { continue }
            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            let name = String(cString: current.pointee.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            var ip = String(cString: host)
            if let pct = ip.firstIndex(of: "%") { ip = String(ip[..<pct]) }
            if family == AF_INET {
                guard !ip.hasPrefix("169.254.") else { continue }
                result.v4[name, default: []].append(ip)
            } else {
                result.v6[name, default: []].append(ip)
            }
        }
        return result
    }

    /// Asks the kernel which source address it would use for a public destination
    /// (UDP connect sends no packet) and maps it back to an interface. This is the
    /// real routing decision, including VPN split-default routes (0/1 + 128/1).
    private func egressInterface(family: Int32, probe: String, addresses: InterfaceAddresses) -> String? {
        let fd = socket(family, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var local = sockaddr_storage()
        var localLen = socklen_t(MemoryLayout<sockaddr_storage>.size)

        if family == AF_INET {
            var dst = sockaddr_in()
            dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dst.sin_family = sa_family_t(AF_INET)
            dst.sin_port = in_port_t(53).bigEndian
            guard inet_pton(AF_INET, probe, &dst.sin_addr) == 1 else { return nil }
            let ok = withUnsafePointer(to: &dst) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            guard ok == 0 else { return nil }
        } else {
            var dst = sockaddr_in6()
            dst.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            dst.sin6_family = sa_family_t(AF_INET6)
            dst.sin6_port = in_port_t(53).bigEndian
            guard inet_pton(AF_INET6, probe, &dst.sin6_addr) == 1 else { return nil }
            let ok = withUnsafePointer(to: &dst) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }
            guard ok == 0 else { return nil }
        }

        let got = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &localLen) }
        }
        guard got == 0 else { return nil }

        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let rc = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, localLen, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            }
        }
        guard rc == 0 else { return nil }
        var ip = String(cString: host)
        if let pct = ip.firstIndex(of: "%") { ip = String(ip[..<pct]) }
        return addresses.interface(owning: ip)
    }

    private func dynamicStore() -> SCDynamicStore? {
        SCDynamicStoreCreate(nil, "IPKillSwitch" as CFString, nil, nil)
    }

    private func globalIPv4Value(_ key: String) -> String? {
        guard let store = dynamicStore(),
              let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let value = dict[key] as? String, !value.isEmpty else { return nil }
        return value
    }

    /// State:/Network/Service/<id>/IPv4 for every active service. VPN services publish
    /// their server in `ServerAddress`, which is what VPN Lock allows through pf.
    private func serviceStates() -> [ServiceState] {
        guard let store = dynamicStore(),
              let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/[^/]+/IPv(4|6)" as CFString) as? [String] else { return [] }
        var byInterface: [String: ServiceState] = [:]
        for key in keys {
            guard let dict = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
                  let iface = dict["InterfaceName"] as? String, !iface.isEmpty else { continue }
            var state = byInterface[iface] ?? ServiceState(interface: iface)
            if key.hasSuffix("/IPv4"), let router = dict["Router"] as? String, IPAddressTools.family(of: router) == .v4 {
                state.router = router
            }
            if let server = dict["ServerAddress"] as? String, !server.isEmpty {
                state.serverAddress = server
            }
            byInterface[iface] = state
        }
        return byInterface.values.sorted { $0.interface < $1.interface }
    }

    /// Resolves a VPN server host name to IPs; IP literals are returned unchanged.
    private func resolve(_ host: String) -> [String] {
        if IPAddressTools.isValid(host) { return [host] }
        var hints = addrinfo()
        hints.ai_socktype = SOCK_DGRAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(res) }
        var out: [String] = []
        var ptr: UnsafeMutablePointer<addrinfo>? = first
        while let cur = ptr {
            defer { ptr = cur.pointee.ai_next }
            guard let addr = cur.pointee.ai_addr else { continue }
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, cur.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.append(String(cString: buf))
            }
        }
        return out
    }

    /// CoreWLAN hides the SSID without Location permission. The command-line
    /// fallbacks are slow, so their answer is cached per network for 60 seconds.
    private func fallbackSSID(device: String, cacheKey: String) -> String? {
        lock.lock()
        if let cache = ssidFallbackCache, cache.key == cacheKey, Date().timeIntervalSince(cache.at) < 60 {
            lock.unlock()
            return cache.ssid
        }
        lock.unlock()

        var ssid: String?
        let output = ProcessRunner.run("/usr/sbin/networksetup", ["-getairportnetwork", device]).stdout
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if output.hasPrefix("Current Wi-Fi Network:") {
            let value = output.replacingOccurrences(of: "Current Wi-Fi Network:", with: "").trimmingCharacters(in: .whitespaces)
            if !value.isEmpty && value != "<redacted>" { ssid = value }
        }
        if ssid == nil {
            let summary = ProcessRunner.run("/usr/sbin/ipconfig", ["getsummary", device]).stdout
            for line in summary.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("SSID :") {
                    let value = trimmed.replacingOccurrences(of: "SSID :", with: "").trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty && value != "<redacted>" { ssid = value }
                    break
                }
            }
        }

        lock.lock()
        ssidFallbackCache = (cacheKey, ssid, Date())
        lock.unlock()
        return ssid
    }
}

/// Small synchronous process runner shared by the inspector and the firewall client.
enum ProcessRunner {
    struct Result {
        var exitCode: Int32
        var stdout: String
        var stderr: String
    }

    static func run(_ executable: String, _ arguments: [String], stdin: String? = nil) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        if stdin == nil {
            process.standardInput = FileHandle.nullDevice
        }
        do {
            try process.run()
            // Read before waiting so a full pipe buffer cannot deadlock the child.
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return Result(
                exitCode: process.terminationStatus,
                stdout: String(data: outData, encoding: .utf8) ?? "",
                stderr: String(data: errData, encoding: .utf8) ?? ""
            )
        } catch {
            return Result(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }
    }
}
