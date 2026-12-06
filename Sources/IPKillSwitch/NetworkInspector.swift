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
}

struct GeoIPInfo {
    var isp: String
    var country: String
    var countryCode: String
    var city: String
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
            .filter { $0.hasPrefix("utun") || $0.hasPrefix("ppp") || $0.hasPrefix("ipsec") || $0.hasPrefix("wg") }
            .sorted()

        let ssid = detectWiFiSSID(wifiDevice: wifiDevice)

        return LocalNetworkInfo(
            localIP: localIP,
            gatewayIP: gatewayIP,
            dnsServers: dnsServers,
            interfaceName: primaryInterface,
            wifiSSID: ssid,
            wifiDevice: wifiDevice,
            vpnActive: !vpnInterfaces.isEmpty,
            vpnInterfaces: vpnInterfaces
        )
    }

    func fetchPublicIP() async -> String? {
        let endpoints = [
            "https://api.ipify.org",
            "https://icanhazip.com",
            "https://ifconfig.me/ip"
        ]

        for urlString in endpoints {
            guard let url = URL(string: urlString) else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { continue }
                if let raw = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   isValidIPAddress(raw) {
                    return raw
                }
            } catch {
                continue
            }
        }
        return nil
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
                let info = GeoIPInfo(isp: isp, country: country, countryCode: countryCode, city: city)
                storeGeoInfo(info, for: ip)
                return info
            }
        } catch {
            return nil
        }
        return nil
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
        return "Connected (\(wifiDevice))"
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
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}
