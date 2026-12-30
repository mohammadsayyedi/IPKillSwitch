import Foundation
import CoreWLAN
import SystemConfiguration
import Darwin

struct LocalNetworkInfo: Equatable {
    var localIP: String
    var gatewayIP: String
    var dnsServers: [String]
    var interfaceName: String
    var wifiSSID: String
    var wifiDevice: String
    var vpnActive: Bool
    var vpnInterfaces: [String]
    var activeVPNInterface: String?
    var systemProxy: SystemProxyInfo
}

struct GeoIPInfo {
    var isp: String
    var country: String
    var countryCode: String
    var city: String
    var reputation: IPReputationInfo
}

final class NetworkInspector {
    private let session: URLSession
    private var geoCache: [String: GeoIPInfo] = [:]
    private let cacheLock = NSLock()
    private var cachedWiFiDevice: String?

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3.0
        config.timeoutIntervalForResource = 4.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpAdditionalHeaders = ["User-Agent": "IPKillSwitch-macOS/1.0"]
        self.session = URLSession(configuration: config)
    }

    func detectWiFiDevice() -> String {
        if let cached = cachedWiFiDevice {
            return cached
        }
        if let ifaceName = CWWiFiClient.shared().interface()?.interfaceName, !ifaceName.isEmpty {
            cachedWiFiDevice = ifaceName
            return ifaceName
        }
        let output = runShellSync("/usr/sbin/networksetup", ["-listallhardwareports"])
        let lines = output.components(separatedBy: .newlines)
        for idx in 0..<lines.count {
            if lines[idx].contains("Wi-Fi") || lines[idx].contains("AirPort") {
                if idx + 1 < lines.count, lines[idx + 1].contains("Device:") {
                    let dev = lines[idx + 1]
                        .replacingOccurrences(of: "Device:", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !dev.isEmpty {
                        cachedWiFiDevice = dev
                        return dev
                    }
                }
            }
        }
        return "en0"
    }

    func inspectLocalNetwork() -> LocalNetworkInfo {
        let wifiDevice = detectWiFiDevice()
        let globalIPv4 = getGlobalIPv4Info()
        let primaryInterface = globalIPv4.primaryInterface ?? wifiDevice
        let gatewayIP = globalIPv4.router ?? getDefaultGatewayFallback() ?? "—"
        let dnsServers = getDNSServers()
        let addresses = getIPv4AddressesByInterface()

        let localIP = addresses[primaryInterface]
            ?? addresses[wifiDevice]
            ?? addresses.first(where: { $0.key.hasPrefix("en") })?.value
            ?? "—"

        let vpnInterfaces = addresses.keys
            .filter { VPNRouteAnalyzer.isVPNInterfaceName($0) }
            .sorted()

        let routeSnapshot = VPNRouteAnalyzer.captureFastSnapshot(vpnInterfaces: vpnInterfaces)
        let activeVPNInterface = routeSnapshot.activeRoutedVPNInterface
        let vpnActive = routeSnapshot.hasActiveRoutedVPN

        let ssid = detectWiFiSSID(wifiDevice: wifiDevice)
        let proxyInfo = getSystemProxyInfo()

        return LocalNetworkInfo(
            localIP: localIP,
            gatewayIP: gatewayIP,
            dnsServers: dnsServers,
            interfaceName: primaryInterface,
            wifiSSID: ssid,
            wifiDevice: wifiDevice,
            vpnActive: vpnActive,
            vpnInterfaces: vpnInterfaces,
            activeVPNInterface: activeVPNInterface,
            systemProxy: proxyInfo
        )
    }

    /// IPv4-only "what is my IP" services. Mixed-family services (icanhazip.com,
    /// ifconfig.me) answered with IPv6 whenever IPv6 was available, and an IPv6
    /// answer compared with an IPv4 baseline fired the kill switch for nothing.
    static let publicIPv4Endpoints = [
        "https://api4.ipify.org",
        "https://ipv4.icanhazip.com",
        "https://v4.ident.me"
    ]

    /// Asks all IPv4 services in parallel using a fresh ephemeral URLSession (so macOS
    /// never reuses stale TCP/TLS keep-alive sockets or cached proxy state across VPN/IP
    /// transitions) and returns as soon as two agree.
    func fetchPublicIPv4Consensus() async -> ConsensusResult {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.5
        config.timeoutIntervalForResource = 3.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.httpShouldUsePipelining = false
        config.httpAdditionalHeaders = [
            "User-Agent": "IPKillSwitch-macOS/1.0",
            "Connection": "close",
            "Cache-Control": "no-cache"
        ]
        let freshSession = URLSession(configuration: config)
        defer { freshSession.finishTasksAndInvalidate() }

        return await withTaskGroup(of: String?.self) { group in
            for urlString in Self.publicIPv4Endpoints {
                guard let url = URL(string: urlString) else { continue }
                group.addTask {
                    var request = URLRequest(url: url)
                    request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                    request.timeoutInterval = 2.5
                    request.setValue("close", forHTTPHeaderField: "Connection")
                    do {
                        let (data, response) = try await freshSession.data(for: request)
                        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
                        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        return IPAddressTools.family(of: raw) == .v4 ? raw : nil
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

    /// Display / compatibility value: the consensus address, if any.
    func fetchPublicIP() async -> String? {
        await fetchPublicIPv4Consensus().displayValue
    }

    /// VPN server addresses macOS publishes for active VPN services
    /// (`ServerAddress` in State:/Network/Service/<id>/IPv4: IKEv2, IPSec, PPP and
    /// NetworkExtension VPNs such as NordVPN). Host names are resolved.
    func vpnServerAddresses() -> [String] {
        guard let store = SCDynamicStoreCreate(nil, "IPKillSwitch" as CFString, nil, nil),
              let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/.*/IPv4" as CFString) as? [String] else {
            return []
        }
        var result: [String] = []
        for key in keys {
            guard let dict = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
                  let iface = dict["InterfaceName"] as? String,
                  IPAddressTools.isTunnelInterface(iface),
                  let server = dict["ServerAddress"] as? String else { continue }
            for ip in Self.resolve(server) where IPAddressTools.isUsableEndpoint(ip) && !result.contains(ip) {
                result.append(ip)
            }
        }
        return result
    }

    private static func resolve(_ host: String) -> [String] {
        if let ip = IPAddressTools.canonical(host) { return [ip] }
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_DGRAM, ai_protocol: 0,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var cur: UnsafeMutablePointer<addrinfo>? = first
        while let ai = cur {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(ai.pointee.ai_addr, ai.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: buf)
                if !out.contains(ip) { out.append(ip) }
            }
            cur = ai.pointee.ai_next
        }
        return out
    }

    private func cachedGeoInfo(for ip: String) -> GeoIPInfo? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return geoCache[ip]
    }

    private func storeGeoInfo(_ info: GeoIPInfo, for ip: String) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        geoCache[ip] = info
    }

    func fetchGeoInfo(for ip: String) async -> GeoIPInfo? {
        guard isValidIPAddress(ip) else { return nil }

        if let cached = cachedGeoInfo(for: ip) {
            return cached
        }

        // Primary: ip-api.com (includes hosting, proxy, mobile, org, as for IP reputation)
        if let url = URL(string: "http://ip-api.com/json/\(ip)?fields=status,country,countryCode,city,isp,org,as,mobile,proxy,hosting") {
            do {
                let (data, response) = try await session.data(from: url)
                if let http = response as? HTTPURLResponse, http.statusCode == 200,
                   let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   (json["status"] as? String) == "success" {
                    let country = json["country"] as? String ?? ""
                    let countryCode = json["countryCode"] as? String ?? ""
                    let city = json["city"] as? String ?? ""
                    let isp = json["isp"] as? String ?? ""
                    let org = json["org"] as? String ?? ""
                    let asn = json["as"] as? String ?? ""
                    let isHosting = json["hosting"] as? Bool ?? false
                    let isProxy = json["proxy"] as? Bool ?? false
                    let isMobile = json["mobile"] as? Bool ?? false
                    let rep = buildReputation(isp: isp, org: org, asn: asn, isHosting: isHosting, isProxy: isProxy, isMobile: isMobile)
                    let info = GeoIPInfo(isp: isp.isEmpty ? org : isp, country: country, countryCode: countryCode, city: city, reputation: rep)
                    storeGeoInfo(info, for: ip)
                    return info
                }
            } catch {
                // Fall through to ipwho.is
            }
        }

        // Fallback: ipwho.is + ASN/ISP datacenter heuristic
        guard let url = URL(string: "https://ipwho.is/\(ip)") else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let country = json["country"] as? String ?? ""
                let countryCode = json["country_code"] as? String ?? ""
                let city = json["city"] as? String ?? ""
                let conn = json["connection"] as? [String: Any]
                let isp = (conn?["isp"] as? String) ?? (conn?["org"] as? String) ?? ""
                let org = (conn?["org"] as? String) ?? ""
                let asnVal = (conn?["asn"] as? Int).map { "AS\($0)" } ?? ""
                let rep = buildReputation(isp: isp, org: org, asn: asnVal, isHosting: false, isProxy: false, isMobile: false)
                let info = GeoIPInfo(isp: isp, country: country, countryCode: countryCode, city: city, reputation: rep)
                storeGeoInfo(info, for: ip)
                return info
            }
        } catch {
            return nil
        }
        return nil
    }

    private func buildReputation(isp: String, org: String, asn: String, isHosting: Bool, isProxy: Bool, isMobile: Bool) -> IPReputationInfo {
        let combined = "\(isp) \(org) \(asn)".lowercased()
        let dcKeywords = [
            "amazon", "aws", "digitalocean", "hetzner", "ovh", "linode", "akamai", "vultr",
            "google cloud", "microsoft", "azure", "oracle", "cloudflare", "m247", "datacamp",
            "choopa", "contabo", "scaleway", "upcloud", "kamatera", "leaseweb", "frantech",
            "buyvm", "ionos", "alibaba", "alicloud", "tencent", "server", "hosting", "vps",
            "datacenter", "data center", "cloud", "colocation"
        ]
        let vpnKeywords = ["vpn", "proxy", "nord", "expressvpn", "surfshark", "mullvad", "proton", "tor exit", "wireguard"]
        let mobileKeywords = ["mobile", "cellular", "wireless", "lte", "5g", "mci", "irancell", "rightel", "t-mobile", "verizon", "vodafone"]

        let heuristicHosting = isHosting || dcKeywords.contains(where: { combined.contains($0) })
        let heuristicProxy = isProxy || vpnKeywords.contains(where: { combined.contains($0) })
        let heuristicMobile = isMobile || mobileKeywords.contains(where: { combined.contains($0) })

        var type: IPReputationType = .residential
        var score = 12

        if heuristicProxy && heuristicHosting {
            type = .proxyVPN
            score = 88
        } else if heuristicProxy {
            type = .proxyVPN
            score = 78
        } else if heuristicHosting {
            type = .datacenter
            score = 65
        } else if heuristicMobile {
            type = .mobile
            score = 18
        } else if combined.trimmingCharacters(in: .whitespaces).isEmpty {
            type = .unknown
            score = 0
        }

        let risk: IPRiskLevel = score >= 70 ? .high : (score >= 35 ? .medium : .low)
        return IPReputationInfo(
            type: type,
            riskLevel: risk,
            fraudScore: score,
            isHosting: heuristicHosting,
            isProxy: heuristicProxy,
            isMobile: heuristicMobile,
            asn: asn,
            org: org.isEmpty ? isp : org
        )
    }

    func getSystemProxyInfo() -> SystemProxyInfo {
        var info = SystemProxyInfo()
        guard let cfDict = SCDynamicStoreCopyProxies(nil),
              let dict = cfDict as? [String: Any] else {
            return info
        }
        if let enabled = dict["HTTPEnable"] as? Int, enabled == 1 {
            info.httpEnabled = true
            info.httpHost = dict["HTTPProxy"] as? String ?? ""
            info.httpPort = dict["HTTPPort"] as? Int ?? 0
        }
        if let enabled = dict["HTTPSEnable"] as? Int, enabled == 1 {
            info.httpsEnabled = true
            info.httpsHost = dict["HTTPSProxy"] as? String ?? ""
            info.httpsPort = dict["HTTPSPort"] as? Int ?? 0
        }
        if let enabled = dict["SOCKSEnable"] as? Int, enabled == 1 {
            info.socksEnabled = true
            info.socksHost = dict["SOCKSProxy"] as? String ?? ""
            info.socksPort = dict["SOCKSPort"] as? Int ?? 0
        }
        return info
    }

    // MARK: - Private Helpers

    private func getGlobalIPv4Info() -> (primaryInterface: String?, router: String?) {
        guard let store = SCDynamicStoreCreate(nil, "IPKillSwitch" as CFString, nil, nil),
              let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any] else {
            return (nil, nil)
        }
        let primary = (dict["PrimaryInterface"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let router = (dict["Router"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return (primary, router)
    }

    private func getDefaultGatewayFallback() -> String? {
        let output = runShellSync("/sbin/route", ["-n", "get", "default"])
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("gateway:") {
                let gw = trimmed.replacingOccurrences(of: "gateway:", with: "").trimmingCharacters(in: .whitespaces)
                if !gw.isEmpty { return gw }
            }
        }
        return nil
    }

    private func getDNSServers() -> [String] {
        var servers: [String] = []
        if let store = SCDynamicStoreCreate(nil, "IPKillSwitch" as CFString, nil, nil),
           let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any],
           let list = dict["ServerAddresses"] as? [String] {
            for item in list where !item.isEmpty && !servers.contains(item) {
                servers.append(item)
            }
        }
        if !servers.isEmpty {
            return servers
        }
        // Fallback via scutil --dns
        let output = runShellSync("/usr/sbin/scutil", ["--dns"])
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("nameserver[") {
                if let colonIdx = trimmed.firstIndex(of: ":") {
                    let ip = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                    if !ip.isEmpty && !servers.contains(ip) {
                        servers.append(ip)
                    }
                }
            }
        }
        return servers
    }

    private func getIPv4AddressesByInterface() -> [String: String] {
        var result: [String: String] = [:]
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return result }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp && !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                               &hostname, socklen_t(hostname.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostname)
                    if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                        result[name] = ip
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return result
    }

    private func detectWiFiSSID(wifiDevice: String) -> String {
        if let ssid = CWWiFiClient.shared().interface(withName: wifiDevice)?.ssid(), !ssid.isEmpty {
            return ssid
        }
        if let ssid = CWWiFiClient.shared().interface()?.ssid(), !ssid.isEmpty {
            return ssid
        }
        // Fallback via networksetup
        let output = runShellSync("/usr/sbin/networksetup", ["-getairportnetwork", wifiDevice])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if output.contains("Current Wi-Fi Network:") {
            let ssid = output
                .replacingOccurrences(of: "Current Wi-Fi Network:", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !ssid.isEmpty && ssid != "<redacted>" {
                return ssid
            }
        }
        // Fallback via ipconfig getsummary
        let summary = runShellSync("/usr/sbin/ipconfig", ["getsummary", wifiDevice])
        for line in summary.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("SSID :") {
                let ssid = trimmed.replacingOccurrences(of: "SSID :", with: "").trimmingCharacters(in: .whitespaces)
                if !ssid.isEmpty && ssid != "<redacted>" {
                    return ssid
                }
            }
        }
        // Check if Wi-Fi power is off
        let power = runShellSync("/usr/sbin/networksetup", ["-getairportpower", wifiDevice])
        if power.lowercased().contains(": off") {
            return "Wi-Fi Off"
        }
        // SSID unknown (no Location permission, or redacted). Report it as unknown
        // instead of inventing "Connected (en0)": comparing that placeholder with a
        // real SSID read later fired the Wi-Fi trigger for nothing.
        return "—"
    }

    private func isValidIPAddress(_ ip: String) -> Bool {
        var sin = sockaddr_in()
        var sin6 = sockaddr_in6()
        return ip.withCString { cstr in
            inet_pton(AF_INET, cstr, &sin.sin_addr) == 1 ||
            inet_pton(AF_INET6, cstr, &sin6.sin6_addr) == 1
        }
    }

    private func runShellSync(_ executable: String, _ arguments: [String]) -> String {
        // ProcessRunner reads the pipes while the process runs; waiting first could
        // deadlock on output larger than the pipe buffer (e.g. scutil --dns).
        ProcessRunner.run(executable, arguments).stdout
    }
}
