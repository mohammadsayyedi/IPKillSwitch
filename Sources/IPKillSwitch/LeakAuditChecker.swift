import Foundation

enum AuditItemStatus: Equatable {
    case unknown
    case pass
    case warn
    case fail
}

struct ExposedPortInfo: Identifiable, Equatable, Hashable {
    var id: String { "\(processName):\(port):\(bindAddress)" }
    let processName: String
    let port: Int
    let bindAddress: String
    let isLANExposed: Bool
}

struct LeakAuditReport: Equatable {
    var checkedAt: Date? = nil
    var isRunning: Bool = false

    // 1. IPv6 Leak
    var ipv6Status: AuditItemStatus = .unknown
    var ipv6Address: String? = nil
    var ipv6DetailFA: String = "هنوز بررسی نشده"
    var ipv6DetailEN: String = "Not checked yet"

    // 2. System Proxy vs Public IP Consistency
    var proxyStatus: AuditItemStatus = .unknown
    var proxyPublicIP: String? = nil
    var directPublicIP: String? = nil
    var proxyDetailFA: String = "هنوز بررسی نشده"
    var proxyDetailEN: String = "Not checked yet"

    // 3. Open Listening Ports (LAN exposure)
    var portsStatus: AuditItemStatus = .unknown
    var listeningPorts: [ExposedPortInfo] = []
    var portsDetailFA: String = "هنوز بررسی نشده"
    var portsDetailEN: String = "Not checked yet"

    var overallStatus: AuditItemStatus {
        let items = [ipv6Status, proxyStatus, portsStatus]
        if items.contains(.fail) { return .fail }
        if items.contains(.warn) { return .warn }
        if items.allSatisfy({ $0 == .pass }) { return .pass }
        return .unknown
    }
}

final class LeakAuditChecker {
    func runAudit(currentPublicIP: String, systemProxy: SystemProxyInfo) async -> LeakAuditReport {
        async let ipv6 = checkIPv6Leak()
        async let proxy = checkProxyConsistency(currentPublicIP: currentPublicIP, systemProxy: systemProxy)
        async let ports = Task.detached(priority: .utility) { self.checkOpenListeningPorts() }.value

        let (ipv6Res, proxyRes, portsRes) = await (ipv6, proxy, ports)

        var report = LeakAuditReport()
        report.checkedAt = Date()
        report.isRunning = false

        report.ipv6Status = ipv6Res.status
        report.ipv6Address = ipv6Res.address
        report.ipv6DetailFA = ipv6Res.fa
        report.ipv6DetailEN = ipv6Res.en

        report.proxyStatus = proxyRes.status
        report.proxyPublicIP = proxyRes.proxyIP
        report.directPublicIP = proxyRes.directIP
        report.proxyDetailFA = proxyRes.fa
        report.proxyDetailEN = proxyRes.en

        report.portsStatus = portsRes.status
        report.listeningPorts = portsRes.ports
        report.portsDetailFA = portsRes.fa
        report.portsDetailEN = portsRes.en

        return report
    }

    // MARK: - 1. IPv6 Leak Check

    private func checkIPv6Leak() async -> (status: AuditItemStatus, address: String?, fa: String, en: String) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3.0
        config.timeoutIntervalForResource = 4.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config)

        guard let url = URL(string: "https://api6.ipify.org") else {
            return (.unknown, nil, "خطا در آدرس تست IPv6", "Invalid IPv6 test URL")
        }

        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, http.statusCode == 200,
               let ip = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               ip.contains(":") {
                return (
                    .fail,
                    ip,
                    "نشت IPv6 شناسایی شد: \(ip) (ممکن است WebRTC یا مرورگر IP واقعی را لو دهد)",
                    "IPv6 Leak Detected: \(ip) (browser/WebRTC may expose real IP)"
                )
            }
            return (
                .pass,
                nil,
                "بدون نشت IPv6 (ترافیک IPv6 مسدود یا غیرفعال است)",
                "No IPv6 Leak (IPv6 unreachable or blocked)"
            )
        } catch {
            return (
                .pass,
                nil,
                "بدون نشت IPv6 (اتصال IPv6 خارجی مسدود است)",
                "No IPv6 Leak (external IPv6 unreachable)"
            )
        }
    }

    // MARK: - 2. System Proxy vs Public IP Consistency

    private func checkProxyConsistency(currentPublicIP: String, systemProxy: SystemProxyInfo) async -> (status: AuditItemStatus, proxyIP: String?, directIP: String?, fa: String, en: String) {
        if !systemProxy.isActive {
            return (
                .pass,
                nil,
                currentPublicIP == "—" ? nil : currentPublicIP,
                "پروکسی سیستم خاموش است (ترافیک مستقیم یا از طریق تونل VPN)",
                "System Proxy is OFF (traffic via direct or VPN tunnel)"
            )
        }

        // Fetch via system proxy (default ephemeral inherits macOS system proxy)
        let proxyConfig = URLSessionConfiguration.ephemeral
        proxyConfig.timeoutIntervalForRequest = 3.5
        proxyConfig.timeoutIntervalForResource = 4.5
        let proxySession = URLSession(configuration: proxyConfig)

        // Fetch directly bypassing system proxy
        let directConfig = URLSessionConfiguration.ephemeral
        directConfig.timeoutIntervalForRequest = 3.5
        directConfig.timeoutIntervalForResource = 4.5
        directConfig.connectionProxyDictionary = [:]
        let directSession = URLSession(configuration: directConfig)

        async let pIP = fetchIP(using: proxySession)
        async let dIP = fetchIP(using: directSession)
        let (proxyIP, directIP) = await (pIP, dIP)

        guard let proxyIP else {
            return (
                .fail,
                nil,
                directIP,
                "پروکسی سیستم (\(systemProxy.summary)) پاسخ نمی‌دهد یا قطع شده است!",
                "System Proxy (\(systemProxy.summary)) is unreachable or dead!"
            )
        }

        if let directIP, directIP == proxyIP {
            return (
                .warn,
                proxyIP,
                directIP,
                "IP پروکسی (\(proxyIP)) با IP مستقیم یکسان است (ممکن است پروکسی بایپس یا VPN سراسری باشد)",
                "Proxy IP (\(proxyIP)) matches Direct IP (proxy may be bypassed or global VPN active)"
            )
        }

        if currentPublicIP != "—" && proxyIP != currentPublicIP {
            return (
                .warn,
                proxyIP,
                directIP,
                "عدم تطابق IP پروکسی (\(proxyIP)) با IP عمومی ثبت‌شده (\(currentPublicIP))",
                "Proxy IP (\(proxyIP)) differs from recorded Public IP (\(currentPublicIP))"
            )
        }

        return (
            .pass,
            proxyIP,
            directIP,
            "پروکسی سیستم (\(systemProxy.summary)) فعال و همخوان با IP عمومی (\(proxyIP))",
            "System Proxy (\(systemProxy.summary)) active & matches Public IP (\(proxyIP))"
        )
    }

    private func fetchIP(using session: URLSession) async -> String? {
        guard let url = URL(string: "https://api.ipify.org") else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            let ip = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ip.isEmpty ? nil : ip
        } catch {
            return nil
        }
    }

    // MARK: - 3. Open Local Listening Ports Check

    private func checkOpenListeningPorts() -> (status: AuditItemStatus, ports: [ExposedPortInfo], fa: String, en: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-iTCP", "-sTCP:LISTEN"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return (.unknown, [], "امکان بررسی پورت‌های باز نبود", "Could not inspect open ports")
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        var seen = Set<String>()
        var ports: [ExposedPortInfo] = []

        for line in output.components(separatedBy: .newlines).dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 9 else { continue }
            let procName = String(parts[0])
            // Find token containing ":" before "(LISTEN)"
            let nameToken = parts.reversed().first(where: { $0.contains(":") && !$0.contains("LISTEN") }).map(String.init) ?? ""
            guard let colonIdx = nameToken.lastIndex(of: ":") else { continue }
            let bind = String(nameToken[..<colonIdx])
            let portStr = String(nameToken[nameToken.index(after: colonIdx)...])
            guard let port = Int(portStr) else { continue }

            let isLocalOnly = bind == "127.0.0.1" || bind == "[::1]" || bind == "localhost"
            let isLANExposed = !isLocalOnly
            let key = "\(procName):\(port):\(bind)"
            if seen.insert(key).inserted {
                ports.append(ExposedPortInfo(
                    processName: procName,
                    port: port,
                    bindAddress: bind,
                    isLANExposed: isLANExposed
                ))
            }
        }

        ports.sort { lhs, rhs in
            if lhs.isLANExposed != rhs.isLANExposed { return lhs.isLANExposed }
            return lhs.port < rhs.port
        }

        let exposed = ports.filter(\.isLANExposed)
        let localOnly = ports.filter { !$0.isLANExposed }

        if exposed.isEmpty {
            return (
                .pass,
                ports,
                "امن: هیچ پورت بازِ در دسترس شبکه (0.0.0.0) یافت نشد (\(localOnly.count) پورت لوکال)",
                "Safe: No LAN-exposed ports (0.0.0.0/*) found (\(localOnly.count) localhost-only)"
            )
        } else {
            let sampleList = exposed.prefix(3).map { "\($0.processName):\($0.port)" }.joined(separator: ", ")
            return (
                .warn,
                ports,
                "\(exposed.count) پورت روی کل شبکه (LAN) باز است: \(sampleList)",
                "\(exposed.count) LAN-exposed port(s) listening on all interfaces: \(sampleList)"
            )
        }
    }
}
