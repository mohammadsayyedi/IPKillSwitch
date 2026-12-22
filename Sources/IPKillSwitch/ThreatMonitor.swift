import Foundation
import SwiftUI
import AppKit
import Darwin

// MARK: - Models

enum ThreatSignatureStatus: Equatable, Hashable {
    case appleSigned
    case developerSigned(authority: String)
    case adHoc
    case unsigned
    case invalid
    case unknown

    func displayName(l10n: L10n) -> String {
        switch self {
        case .appleSigned:
            return l10n.t("امضای رسمی اپل", "Apple Signed")
        case .developerSigned(let auth):
            return auth.isEmpty ? l10n.t("امضای توسعه‌دهنده", "Developer Signed") : auth
        case .adHoc:
            return l10n.t("امضای محلی (Ad-Hoc)", "Ad-Hoc Signed")
        case .unsigned:
            return l10n.t("بدون امضا (Unsigned)", "Unsigned")
        case .invalid:
            return l10n.t("امضای نامعتبر/دستکاری‌شده", "Invalid Signature")
        case .unknown:
            return l10n.t("نامشخص", "Unknown")
        }
    }

    var isTrustedSignature: Bool {
        switch self {
        case .appleSigned, .developerSigned: return true
        default: return false
        }
    }

    var color: Color {
        switch self {
        case .appleSigned: return .green
        case .developerSigned: return .blue
        case .adHoc: return .orange
        case .unsigned, .invalid: return .red
        case .unknown: return .secondary
        }
    }
}

enum ThreatSeverity: String, CaseIterable, Comparable {
    case safe
    case low
    case suspicious
    case critical

    var rank: Int {
        switch self {
        case .safe: return 0
        case .low: return 1
        case .suspicious: return 2
        case .critical: return 3
        }
    }

    static func < (lhs: ThreatSeverity, rhs: ThreatSeverity) -> Bool {
        lhs.rank < rhs.rank
    }

    func title(l10n: L10n) -> String {
        switch self {
        case .safe: return l10n.t("امن", "Safe")
        case .low: return l10n.t("کم‌خطر", "Low")
        case .suspicious: return l10n.t("مشکوک", "Suspicious")
        case .critical: return l10n.t("بحرانی / تروجان", "Critical")
        }
    }

    var color: Color {
        switch self {
        case .safe: return .green
        case .low: return .blue
        case .suspicious: return .orange
        case .critical: return .red
        }
    }

    var icon: String {
        switch self {
        case .safe: return "checkmark.shield.fill"
        case .low: return "info.circle.fill"
        case .suspicious: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }
}

struct ThreatReasonItem: Identifiable, Hashable {
    let id = UUID()
    let titleFA: String
    let titleEN: String
    let detailFA: String
    let detailEN: String
    let points: Int
}

struct OutboundConnectionRecord: Identifiable, Hashable {
    let id: String
    let pid: Int32
    let parentPID: Int32
    let parentProcessName: String
    let commandLine: String
    let processName: String
    let executablePath: String
    let binarySHA256: String?
    let user: String
    let protocolType: String
    let localEndpoint: String
    let remoteIP: String
    let remotePort: Int
    let remoteHostname: String?
    let geoIP: RemoteGeoIPInfo?
    let state: String
    let bytesOut: UInt64
    let bytesIn: UInt64
    let bytesOutPerSec: Double
    let bytesInPerSec: Double
    let signatureStatus: ThreatSignatureStatus
    let persistenceEntry: PersistenceEntry?
    let threatScore: Int
    let severity: ThreatSeverity
    let reasons: [ThreatReasonItem]
    let beaconCount: Int
    let lastSeen: Date

    var formattedBytesOut: String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesOut), countStyle: .binary)
    }

    var formattedBytesIn: String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesIn), countStyle: .binary)
    }

    var formattedOutRate: String {
        Self.formatRate(bytesOutPerSec)
    }

    var formattedInRate: String {
        Self.formatRate(bytesInPerSec)
    }

    static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1 { return "0 B/s" }
        let formatted = ByteCountFormatter.string(fromByteCount: Int64(bytesPerSec), countStyle: .binary)
        return "\(formatted)/s"
    }

    var remoteDisplay: String {
        if let host = remoteHostname, !host.isEmpty, host != remoteIP {
            return "\(host) (\(remoteIP):\(remotePort))"
        }
        return "\(remoteIP):\(remotePort)"
    }
}

// MARK: - Threat Scanner Engine (Actor)

actor ThreatScannerService {
    private var signatureCache: [String: ThreatSignatureStatus] = [:]
    private var pathCache: [Int32: String] = [:]
    private var dnsCache: [String: String] = [:]
    private var dnsInFlight: Set<String> = []
    private var previousActiveBeaconKeys: Set<String> = []
    private var beaconCycleCount: [String: Int] = [:]
    private var previousTrafficByPID: [Int32: (bytesIn: UInt64, bytesOut: UInt64, timestamp: Date)] = [:]
    private let geoIPService = RemoteGeoIPService()
    private let hashService = BinaryHashService()

    private struct PSProcessSnapshot {
        let pid: Int32
        let ppid: Int32
        let commandLine: String
        let comm: String
    }

    static let suspiciousCmdPatterns: [(pattern: String, fa: String, en: String)] = [
        ("/dev/tcp/", "الگوی Reverse Shell با Bash (/dev/tcp)", "Bash TCP reverse shell redirection"),
        ("base64 -d", "اجرای پیلود رمزگشایی‌شده Base64", "Base64-decoded payload execution"),
        ("base64 --decode", "اجرای پیلود رمزگشایی‌شده Base64", "Base64-decoded payload execution"),
        ("nc -e", "الگوی Reverse Shell با Netcat (-e)", "Netcat reverse shell (-e)"),
        ("mkfifo", "الگوی Named Pipe Reverse Shell", "Named pipe reverse shell pattern"),
        ("python -c", "اجرای مستقیم اسکریپت تک‌خطی Python", "Inline Python one-liner execution"),
        ("python3 -c", "اجرای مستقیم اسکریپت تک‌خطی Python3", "Inline Python3 one-liner execution"),
        ("osascript -e", "اجرای مستقیم دستور AppleScript", "Inline AppleScript execution")
    ]

    static let suspiciousPorts: [Int: (fa: String, en: String)] = [
        4444: ("پورت پیش‌فرض Metasploit / Reverse Shell", "Metasploit / Reverse Shell default port"),
        1337: ("پورت رایج Backdoor / C2", "Common backdoor / C2 port"),
        31337: ("پورت کلاسیک تروجان (Back Orifice)", "Classic Trojan / Back Orifice port"),
        6667: ("پورت بات‌نت IRC C2", "IRC Botnet C2 port"),
        6668: ("پورت بات‌نت IRC C2", "IRC Botnet C2 port"),
        6697: ("پورت بات‌نت IRC-TLS", "IRC-over-TLS C2 port"),
        5555: ("پورت رایج RAT / اکسپلویت", "Common RAT / exploit port"),
        9001: ("پورت رله Tor / C2", "Tor / C2 relay port"),
        9050: ("پورت پروکسی SOCKS Tor", "Tor SOCKS proxy port"),
        8081: ("پورت رایج بدافزار / پروکسی C2", "Common malware C2 / proxy port"),
        2323: ("پورت بات‌نت Telnet", "Telnet botnet port"),
        23: ("پروتکل بدون رمزنگاری Telnet", "Unencrypted Telnet"),
        21: ("پروتکل بدون رمزنگاری FTP", "Unencrypted FTP"),
        3389: ("پروتکل Remote Desktop (RDP)", "Remote Desktop (RDP)")
    ]

    static let suspiciousPathPrefixes: [String] = [
        "/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/Users/Shared/"
    ]

    static let expectedHighUploadProcesses: Set<String> = [
        "Safari", "Google Chrome", "Google Chrome Helper", "Firefox", "Arc", "Brave Browser",
        "Microsoft Edge", "Dropbox", "OneDrive", "Google Drive", "cloudd", "nsurlsessiond",
        "Zoom", "zoom.us", "Slack", "Discord", "Telegram", "WhatsApp", "FaceTime", "avconferenced"
    ]

    static let lolbinNames: Set<String> = [
        "curl", "wget", "nc", "ncat", "netcat", "python", "python3", "perl", "ruby",
        "osascript", "bash", "sh", "zsh", "php", "socat", "ssh", "scp", "rsync"
    ]

    static let tunnelBypassProcesses: Set<String> = [
        "ngrok", "cloudflared", "frpc", "frps", "chisel", "bore", "localtunnel",
        "tor", "v2ray", "xray", "sing-box", "clash", "clash-meta", "mihomo",
        "ss-local", "sslocal", "shadowsocks", "trojan", "trojan-go",
        "hysteria", "hysteria2", "naive", "autossh", "socat", "stunnel",
        "tailscaled", "zerotier-one", "warp-svc", "psiphon", "lantern",
        "wireguard-go", "openvpn", "nekoray", "hiddify", "v2rayn", "proxychains4"
    ]

    static let tunnelBypassPorts: [Int: (fa: String, en: String)] = [
        1080: ("پورت پروکسی SOCKS4/5", "SOCKS4/5 proxy tunnel port"),
        1081: ("پورت جایگزین SOCKS", "Alternate SOCKS proxy port"),
        1194: ("پورت تونل OpenVPN", "OpenVPN tunnel port"),
        1701: ("پورت تونل L2TP", "L2TP VPN tunnel port"),
        1723: ("پورت تونل PPTP", "PPTP VPN tunnel port"),
        2408: ("پورت تونل Cloudflare WARP", "Cloudflare WARP tunnel port"),
        3128: ("پورت پروکسی HTTP/HTTPS", "HTTP/HTTPS proxy port"),
        4500: ("پورت تونل IPsec NAT-T", "IPsec NAT-T tunnel port"),
        7890: ("پورت پروکسی Clash", "Clash proxy tunnel port"),
        7891: ("پورت SOCKS کلش", "Clash SOCKS tunnel port"),
        8118: ("پورت پروکسی Privoxy", "Privoxy HTTP proxy port"),
        8388: ("پورت Shadowsocks", "Shadowsocks tunnel port"),
        853: ("پورت دور زدن DNS (DoT)", "DNS-over-TLS (DoT) bypass port"),
        9050: ("پورت پروکسی Tor SOCKS", "Tor SOCKS proxy port"),
        9150: ("پورت Tor Browser", "Tor Browser SOCKS port"),
        10808: ("پورت V2Ray / Xray SOCKS", "V2Ray / Xray SOCKS port"),
        10809: ("پورت V2Ray / Xray HTTP", "V2Ray / Xray HTTP port"),
        51820: ("پورت تونل WireGuard", "WireGuard VPN tunnel port")
    ]

    nonisolated static func isTunnelBypassProcess(_ processName: String, executablePath: String = "") -> Bool {
        let lowerName = processName.lowercased()
        if tunnelBypassProcesses.contains(lowerName) { return true }
        if !executablePath.isEmpty {
            let last = (executablePath as NSString).lastPathComponent.lowercased()
            if tunnelBypassProcesses.contains(last) { return true }
        }
        return false
    }

    nonisolated static func isPrivateOrLocalIP(_ ip: String) -> Bool {
        if ip == "127.0.0.1" || ip == "::1" || ip == "localhost" { return true }
        if ip.hasPrefix("10.") || ip.hasPrefix("192.168.") || ip.hasPrefix("169.254.") { return true }
        if ip.hasPrefix("fe80:") || ip.hasPrefix("fc") || ip.hasPrefix("fd") { return true }
        if ip.hasPrefix("172.") {
            let parts = ip.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        return false
    }

    nonisolated static func isValidIP(_ ip: String) -> Bool {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        var sin = sockaddr_in()
        if trimmed.withCString({ inet_pton(AF_INET, $0, &sin.sin_addr) }) == 1 { return true }
        var sin6 = sockaddr_in6()
        if trimmed.withCString({ inet_pton(AF_INET6, $0, &sin6.sin6_addr) }) == 1 { return true }
        return false
    }

    func scan(
        trustedProcesses: Set<String>,
        threatFeedIPs: Set<String>,
        blockedIPs: Set<String>,
        antiTunnelGuardEnabled: Bool = true,
        allowedVPNServerIP: String = "",
        persistenceItems: [PersistenceEntry] = []
    ) async -> [OutboundConnectionRecord] {
        async let lsofTask = Self.runCommand("/usr/sbin/lsof", arguments: ["-i", "-n", "-P", "-F", "pcLnPT"], timeout: 5.0)
        async let nettopTask = fetchProcessTraffic()
        async let psTask = captureProcessTable()

        let lsofOutput = await lsofTask.stdout
        let trafficByPID = await nettopTask
        let psSnapshot = await psTask
        let now = Date()

        // Calculate real-time bytes/sec rate per PID by diffing cumulative nettop counters
        var rateByPID: [Int32: (inBps: Double, outBps: Double)] = [:]
        for (pid, curr) in trafficByPID {
            if let prev = previousTrafficByPID[pid] {
                let dt = now.timeIntervalSince(prev.timestamp)
                if dt > 0.2 {
                    let deltaIn = curr.bytesIn >= prev.bytesIn ? Double(curr.bytesIn - prev.bytesIn) : 0
                    let deltaOut = curr.bytesOut >= prev.bytesOut ? Double(curr.bytesOut - prev.bytesOut) : 0
                    rateByPID[pid] = (deltaIn / dt, deltaOut / dt)
                }
            }
            previousTrafficByPID[pid] = (curr.bytesIn, curr.bytesOut, now)
        }
        let activePIDs = Set(trafficByPID.keys)
        previousTrafficByPID = previousTrafficByPID.filter { activePIDs.contains($0.key) }

        let rawEntries = parseLsof(lsofOutput)
        var uniqueEntries: [RawSocket] = []
        var seen = Set<String>()
        for item in rawEntries {
            let id = "\(item.pid)-\(item.proto)-\(item.remoteIP):\(item.remotePort)"
            if seen.insert(id).inserted {
                uniqueEntries.append(item)
            }
        }

        // Resolve binary paths
        var pathByPID: [Int32: String] = [:]
        var uniquePaths = Set<String>()
        for entry in uniqueEntries {
            if pathByPID[entry.pid] == nil {
                let p = inspectPath(for: entry.pid, fallback: entry.command)
                pathByPID[entry.pid] = p
                if p.hasPrefix("/") { uniquePaths.insert(p) }
            }
        }

        // Parallel code signature verification
        var sigByPath: [String: ThreatSignatureStatus] = [:]
        var uncachedPaths: [String] = []
        for path in uniquePaths {
            if let cached = signatureCache[path] {
                sigByPath[path] = cached
            } else {
                uncachedPaths.append(path)
            }
        }

        if !uncachedPaths.isEmpty {
            await withTaskGroup(of: (String, ThreatSignatureStatus).self) { group in
                for path in uncachedPaths {
                    group.addTask {
                        let status = await Self.checkCodeSignature(path: path)
                        return (path, status)
                    }
                }
                for await (path, status) in group {
                    sigByPath[path] = status
                    signatureCache[path] = status
                }
            }
        }

        // Map persistence items by executable path
        var persistenceByPath: [String: PersistenceEntry] = [:]
        for p in persistenceItems where !p.executablePath.isEmpty {
            persistenceByPath[p.executablePath] = p
        }

        // Compute cached SHA-256 hashes for unique paths
        var shaByPath: [String: String] = [:]
        for path in uniquePaths {
            if let sha = await hashService.sha256(for: path) {
                shaByPath[path] = sha
            }
        }

        // Update accurate reconnection-cycle beacon tracker (increments only on new/re-established connections)
        var currentBeaconKeys = Set<String>()
        for entry in uniqueEntries {
            let key = "\(entry.pid)-\(entry.remoteIP)"
            currentBeaconKeys.insert(key)
            if !previousActiveBeaconKeys.contains(key) {
                beaconCycleCount[key] = (beaconCycleCount[key] ?? 0) + 1
            }
        }
        previousActiveBeaconKeys = currentBeaconKeys

        var records: [OutboundConnectionRecord] = []

        for entry in uniqueEntries {
            let connID = "\(entry.pid)-\(entry.proto)-\(entry.remoteIP):\(entry.remotePort)"
            let execPath = pathByPID[entry.pid] ?? entry.command
            let sig = sigByPath[execPath] ?? .unknown
            let sha = shaByPath[execPath]
            let persistence = persistenceByPath[execPath]

            let psEntry = psSnapshot[entry.pid]
            let ppid = psEntry?.ppid ?? 0
            let parentName = psSnapshot[ppid]?.comm ?? (ppid == 1 ? "launchd" : "Unknown")
            let cmdLine = psEntry?.commandLine ?? execPath

            let beaconKey = "\(entry.pid)-\(entry.remoteIP)"
            let beaconCount = beaconCycleCount[beaconKey] ?? 1

            let traffic = trafficByPID[entry.pid] ?? (bytesIn: 0, bytesOut: 0)
            let rates = rateByPID[entry.pid] ?? (inBps: 0, outBps: 0)
            let hostname = getCachedHostnameOrResolveAsync(ip: entry.remoteIP)
            let geoIP = await geoIPService.getCachedOrFetchAsync(ip: entry.remoteIP)

            let (score, severity, reasons) = evaluateThreat(
                processName: entry.command,
                executablePath: execPath,
                commandLine: cmdLine,
                remoteIP: entry.remoteIP,
                remotePort: entry.remotePort,
                remoteHostname: hostname,
                protocolType: entry.proto,
                bytesOut: traffic.bytesOut,
                bytesIn: traffic.bytesIn,
                bytesOutPerSec: rates.outBps,
                signatureStatus: sig,
                beaconCount: beaconCount,
                trustedProcesses: trustedProcesses,
                threatFeedIPs: threatFeedIPs,
                blockedIPs: blockedIPs,
                antiTunnelGuardEnabled: antiTunnelGuardEnabled,
                allowedVPNServerIP: allowedVPNServerIP
            )

            records.append(OutboundConnectionRecord(
                id: connID,
                pid: entry.pid,
                parentPID: ppid,
                parentProcessName: parentName,
                commandLine: cmdLine,
                processName: entry.command,
                executablePath: execPath,
                binarySHA256: sha,
                user: entry.user,
                protocolType: entry.proto,
                localEndpoint: entry.localEndpoint,
                remoteIP: entry.remoteIP,
                remotePort: entry.remotePort,
                remoteHostname: hostname,
                geoIP: geoIP,
                state: entry.state,
                bytesOut: traffic.bytesOut,
                bytesIn: traffic.bytesIn,
                bytesOutPerSec: rates.outBps,
                bytesInPerSec: rates.inBps,
                signatureStatus: sig,
                persistenceEntry: persistence,
                threatScore: score,
                severity: severity,
                reasons: reasons,
                beaconCount: beaconCount,
                lastSeen: now
            ))
        }

        return records.sorted {
            if $0.threatScore != $1.threatScore { return $0.threatScore > $1.threatScore }
            if $0.bytesOutPerSec != $1.bytesOutPerSec { return $0.bytesOutPerSec > $1.bytesOutPerSec }
            if $0.bytesOut != $1.bytesOut { return $0.bytesOut > $1.bytesOut }
            return $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending
        }
    }

    private func captureProcessTable() async -> [Int32: PSProcessSnapshot] {
        let result = await Self.runCommand("/bin/ps", arguments: ["-ax", "-o", "pid=,ppid=,args="], timeout: 4.0)
        guard result.exitCode == 0 else { return [:] }

        var table: [Int32: PSProcessSnapshot] = [:]
        for line in result.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 3,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]) else {
                continue
            }
            let args = String(parts[2])
            let firstToken = args.split(separator: " ", maxSplits: 1).first.map(String.init) ?? args
            let comm = URL(fileURLWithPath: firstToken).lastPathComponent
            table[pid] = PSProcessSnapshot(pid: pid, ppid: ppid, commandLine: args, comm: comm)
        }
        return table
    }

    private func evaluateThreat(
        processName: String,
        executablePath: String,
        commandLine: String,
        remoteIP: String,
        remotePort: Int,
        remoteHostname: String?,
        protocolType: String,
        bytesOut: UInt64,
        bytesIn: UInt64,
        bytesOutPerSec: Double,
        signatureStatus: ThreatSignatureStatus,
        beaconCount: Int,
        trustedProcesses: Set<String>,
        threatFeedIPs: Set<String>,
        blockedIPs: Set<String>,
        antiTunnelGuardEnabled: Bool,
        allowedVPNServerIP: String
    ) -> (Int, ThreatSeverity, [ThreatReasonItem]) {
        if trustedProcesses.contains(processName) || trustedProcesses.contains(executablePath) {
            return (0, .safe, [
                ThreatReasonItem(
                    titleFA: "برنامه مورد اعتماد کاربر",
                    titleEN: "Trusted Process",
                    detailFA: "توسط کاربر در لیست مجاز (Allowlist) قرار گرفته است.",
                    detailEN: "Explicitly allowlisted by user.",
                    points: 0
                )
            ])
        }

        let isLocal = Self.isPrivateOrLocalIP(remoteIP)
        var score = 0
        var reasons: [ThreatReasonItem] = []

        if antiTunnelGuardEnabled {
            let trimmedVPN = allowedVPNServerIP.trimmingCharacters(in: .whitespacesAndNewlines)
            let isConfiguredVPN = !trimmedVPN.isEmpty && remoteIP == trimmedVPN

            if Self.isTunnelBypassProcess(processName, executablePath: executablePath) {
                score += 65
                reasons.append(ThreatReasonItem(
                    titleFA: "ابزار تونل‌زنی / دور زدن VPN غیرمجاز",
                    titleEN: "Unauthorized Self-Tunnel / Proxy Tool",
                    detailFA: "برنامه \(processName) یک ابزار تونل‌زنی یا پروکسی است که در حال اتصال به \(remoteIP):\(remotePort) می‌باشد.",
                    detailEN: "\(processName) is a known tunneling/proxy binary connecting to \(remoteIP):\(remotePort).",
                    points: 65
                ))
            }

            if !isLocal && !isConfiguredVPN, let tunnelPort = Self.tunnelBypassPorts[remotePort] {
                score += 45
                reasons.append(ThreatReasonItem(
                    titleFA: "پورت تونل‌زنی / دور زدن VPN (\(remotePort))",
                    titleEN: "VPN Bypass / Tunnel Port (\(remotePort))",
                    detailFA: "\(tunnelPort.fa) — اتصال خروجی به \(remoteIP):\(remotePort).",
                    detailEN: "\(tunnelPort.en) — outbound connection to \(remoteIP):\(remotePort).",
                    points: 45
                ))
            }
        }

        if threatFeedIPs.contains(remoteIP) || blockedIPs.contains(remoteIP) {
            score += 55
            reasons.append(ThreatReasonItem(
                titleFA: "IP موجود در لیست سیاه / تهدید",
                titleEN: "Blocklisted / Threat Intelligence IP",
                detailFA: "آدرس \(remoteIP) در لیست مسدود یا لیست تهدیدها قرار دارد.",
                detailEN: "\(remoteIP) matches your blocklist or threat watchlist.",
                points: 55
            ))
        }

        switch signatureStatus {
        case .invalid:
            score += 45
            reasons.append(ThreatReasonItem(
                titleFA: "امضای دیجیتال نامعتبر یا دستکاری‌شده",
                titleEN: "Invalid / Tampered Code Signature",
                detailFA: "امضای فایل اجرایی تایید نشد — نشانه قوی بدافزار یا دستکاری.",
                detailEN: "Binary signature failed verification — strong malware/tampering indicator.",
                points: 45
            ))
        case .unsigned:
            let pts = isLocal ? 15 : 35
            score += pts
            reasons.append(ThreatReasonItem(
                titleFA: "فایل بدون امضا در حال ارسال دیتا",
                titleEN: "Unsigned Binary Sending Outbound Traffic",
                detailFA: "این برنامه هیچ امضای معتبر اپل یا توسعه‌دهنده ندارد.",
                detailEN: "Process has no valid Apple or Developer code signature.",
                points: pts
            ))
        case .adHoc:
            if !isLocal {
                score += 20
                reasons.append(ThreatReasonItem(
                    titleFA: "امضای محلی (Ad-Hoc)",
                    titleEN: "Ad-Hoc Signed Binary",
                    detailFA: "برنامه به‌صورت محلی امضا شده و دارای گواهی رسمی توسعه‌دهنده نیست.",
                    detailEN: "Locally signed binary without an identified Developer ID.",
                    points: 20
                ))
            }
        case .appleSigned, .developerSigned, .unknown:
            break
        }

        let lowerPath = executablePath.lowercased()
        if Self.suspiciousPathPrefixes.contains(where: { executablePath.hasPrefix($0) }) {
            score += 35
            reasons.append(ThreatReasonItem(
                titleFA: "اجرا از پوشه موقت (Temp/Shared)",
                titleEN: "Executed from Temporary Directory",
                detailFA: "مسیر: \(executablePath) — تروجان‌ها و دراپرها اغلب از پوشه موقت اجرا می‌شوند.",
                detailEN: "Path: \(executablePath). Droppers and trojans often execute from temp folders.",
                points: 35
            ))
        } else if executablePath.contains("/.") && !executablePath.contains("/.Trash") {
            score += 25
            reasons.append(ThreatReasonItem(
                titleFA: "اجرا از پوشه مخفی",
                titleEN: "Executed from Hidden Directory",
                detailFA: "فایل اجرایی داخل پوشه مخفی (\(executablePath)) قرار دارد.",
                detailEN: "Binary runs from a hidden dot-folder (\(executablePath)).",
                points: 25
            ))
        } else if lowerPath.contains("/downloads/") {
            score += 20
            reasons.append(ThreatReasonItem(
                titleFA: "اجرا مستقیم از پوشه Downloads",
                titleEN: "Executed Directly from Downloads",
                detailFA: "فایل بدون نصب، مستقیماً از Downloads در حال ارسال دیتا است.",
                detailEN: "Uninstalled binary running directly from Downloads.",
                points: 20
            ))
        }

        if let portInfo = Self.suspiciousPorts[remotePort] {
            let pts = [4444, 31337, 1337, 6667].contains(remotePort) ? 35 : 20
            score += pts
            reasons.append(ThreatReasonItem(
                titleFA: "پورت مقصد مشکوک (\(remotePort))",
                titleEN: "Suspicious Remote Port (\(remotePort))",
                detailFA: portInfo.fa,
                detailEN: portInfo.en,
                points: pts
            ))
        }

        if !isLocal && Self.lolbinNames.contains(processName.lowercased()) {
            score += 20
            reasons.append(ThreatReasonItem(
                titleFA: "ابزار خط فرمان با اتصال خارجی",
                titleEN: "CLI / Script Tool Making External Connection",
                detailFA: "پروسس \(processName) به IP خارجی \(remoteIP):\(remotePort) متصل شده است.",
                detailEN: "\(processName) is communicating with external IP \(remoteIP):\(remotePort).",
                points: 20
            ))
        }

        // Suspicious command-line forensics (Reverse shells, inline staged payloads)
        let lowerCmd = commandLine.lowercased()
        if !isLocal {
            for item in Self.suspiciousCmdPatterns where lowerCmd.contains(item.pattern) {
                score += 25
                reasons.append(ThreatReasonItem(
                    titleFA: "الگوی مشکوک در خط فرمان (EDR)",
                    titleEN: "Suspicious Command-Line Pattern (EDR)",
                    detailFA: "\(item.fa): \(String(commandLine.prefix(100)))",
                    detailEN: "\(item.en): \(String(commandLine.prefix(100)))",
                    points: 25
                ))
                break
            }
        }

        let fiveMB: UInt64 = 5 * 1024 * 1024
        let oneMB: UInt64 = 1024 * 1024
        let highUploadRateBps: Double = 250 * 1024 // 250 KB/s active upload
        if !isLocal && !Self.expectedHighUploadProcesses.contains(processName) {
            if bytesOutPerSec >= highUploadRateBps && !signatureStatus.isTrustedSignature {
                score += 30
                let rateStr = OutboundConnectionRecord.formatRate(bytesOutPerSec)
                reasons.append(ThreatReasonItem(
                    titleFA: "خروج سریع و فعال دیتا (آپلود لحظه‌ای بالا)",
                    titleEN: "Active High-Speed Outbound Exfiltration",
                    detailFA: "برنامه نامعتبر با سرعت لحظه‌ای \(rateStr) در حال ارسال دیتا به \(remoteIP) است.",
                    detailEN: "Untrusted process actively uploading at \(rateStr) to \(remoteIP).",
                    points: 30
                ))
            } else if bytesOut >= fiveMB && bytesOut > bytesIn * 2 {
                score += 30
                let formatted = ByteCountFormatter.string(fromByteCount: Int64(bytesOut), countStyle: .binary)
                reasons.append(ThreatReasonItem(
                    titleFA: "احتمال خروج غیرمجاز دیتا (آپلود بالا)",
                    titleEN: "Potential Data Exfiltration (High Upload)",
                    detailFA: "حجم \(formatted) دیتا توسط یک پروسس غیرمرورگر به خارج ارسال شده است.",
                    detailEN: "Sent \(formatted) outbound with upload-heavy ratio from a non-browser process.",
                    points: 30
                ))
            } else if bytesOut >= oneMB && !signatureStatus.isTrustedSignature {
                score += 20
                let formatted = ByteCountFormatter.string(fromByteCount: Int64(bytesOut), countStyle: .binary)
                reasons.append(ThreatReasonItem(
                    titleFA: "آپلود دیتا توسط برنامه نامعتبر",
                    titleEN: "Untrusted Process Uploading Data",
                    detailFA: "برنامه بدون امضای معتبر \(formatted) به \(remoteIP) ارسال کرده است.",
                    detailEN: "Untrusted binary transmitted \(formatted) to \(remoteIP).",
                    points: 20
                ))
            }
        }

        if !isLocal && beaconCount >= 5 && !signatureStatus.isTrustedSignature {
            score += 25
            reasons.append(ThreatReasonItem(
                titleFA: "الگوی اتصال مجدد منظم بات‌گونه (Beaconing)",
                titleEN: "Periodic Reconnection Pattern (Beaconing)",
                detailFA: "\(beaconCount) چرخه اتصال مجدد به \(remoteIP) مشاهده شد (مشابه رفتار بات/C2).",
                detailEN: "Observed \(beaconCount) distinct reconnection cycles to \(remoteIP), typical of bot/C2 traffic.",
                points: 25
            ))
        }

        if !isLocal && remotePort == 80 && protocolType == "TCP" {
            score += 10
            reasons.append(ThreatReasonItem(
                titleFA: "ارسال دیتای بدون رمزنگاری (HTTP:80)",
                titleEN: "Unencrypted Plaintext Traffic (HTTP:80)",
                detailFA: "اطلاعات بدون رمزنگاری TLS روی پورت 80 ارسال می‌شوند.",
                detailEN: "Data transmitted over port 80 without TLS encryption.",
                points: 10
            ))
        }

        if !isLocal && (remoteHostname == nil || remoteHostname == remoteIP) && !signatureStatus.isTrustedSignature {
            score += 10
            reasons.append(ThreatReasonItem(
                titleFA: "اتصال مستقیم به IP بدون دامنه",
                titleEN: "Direct IP Connection (No Reverse DNS)",
                detailFA: "برنامه نامعتبر مستقیماً به \(remoteIP) بدون نام دامنه متصل شده است.",
                detailEN: "Untrusted process connects directly to \(remoteIP) without a resolved hostname.",
                points: 10
            ))
        }

        let finalScore = min(100, score)
        let severity: ThreatSeverity
        switch finalScore {
        case 60...100: severity = .critical
        case 30..<60: severity = .suspicious
        case 10..<30: severity = .low
        default: severity = .safe
        }

        return (finalScore, severity, reasons)
    }

    // MARK: - Helpers

    private struct RawSocket {
        let pid: Int32
        let command: String
        let user: String
        let proto: String
        let localEndpoint: String
        let remoteIP: String
        let remotePort: Int
        let state: String
    }

    private func inspectPath(for pid: Int32, fallback: String) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let res = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        if res > 0 {
            let path = String(cString: buffer)
            pathCache[pid] = path
            return path
        }
        return pathCache[pid] ?? fallback
    }

    nonisolated private static func checkCodeSignature(path: String) async -> ThreatSignatureStatus {
        let result = await runCommand("/usr/bin/codesign", arguments: ["-dv", "--verbose=2", path], timeout: 3.5)
        let output = result.stderr + "\n" + result.stdout
        if result.exitCode != 0 {
            if output.localizedCaseInsensitiveContains("not signed at all") { return .unsigned }
            if output.localizedCaseInsensitiveContains("invalid") || output.localizedCaseInsensitiveContains("modified") { return .invalid }
            return .unknown
        }
        if output.contains("Authority=Software Signing") || output.contains("Authority=Apple Code Signing Certification Authority") {
            return .appleSigned
        }
        if output.contains("Signature=adhoc") { return .adHoc }
        if let line = output.components(separatedBy: .newlines).first(where: { $0.hasPrefix("Authority=") }) {
            let auth = line.replacingOccurrences(of: "Authority=", with: "").trimmingCharacters(in: .whitespaces)
            return .developerSigned(authority: auth)
        }
        return .adHoc
    }

    private func parseLsof(_ output: String) -> [RawSocket] {
        var list: [RawSocket] = []
        var pid: Int32 = 0
        var cmd = ""
        var user = ""
        var proto = "TCP"
        var name = ""
        var state = ""

        func flush() {
            guard pid > 0, !name.isEmpty, name.contains("->") else { return }
            let parts = name.components(separatedBy: "->")
            guard parts.count == 2, let (ip, port) = parseHostPort(parts[1]) else { return }
            list.append(RawSocket(
                pid: pid,
                command: cmd,
                user: user,
                proto: proto,
                localEndpoint: parts[0],
                remoteIP: ip,
                remotePort: port,
                state: state.isEmpty ? (proto == "UDP" ? "ACTIVE" : "CONNECTED") : state
            ))
        }

        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let prefix = line.first else { continue }
            let value = String(line.dropFirst())
            switch prefix {
            case "p":
                flush()
                name = ""
                state = ""
                pid = Int32(value) ?? 0
            case "c": cmd = value
            case "L": user = value
            case "P": proto = value
            case "n":
                if !name.isEmpty { flush(); state = "" }
                name = value
            case "T":
                if value.hasPrefix("ST=") { state = String(value.dropFirst(3)) }
            default: break
            }
        }
        flush()
        return list
    }

    private func parseHostPort(_ endpoint: String) -> (String, Int)? {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") {
            guard let closeIdx = trimmed.firstIndex(of: "]") else { return nil }
            let ip = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
            let after = trimmed[trimmed.index(after: closeIdx)...]
            guard after.hasPrefix(":"), let port = Int(after.dropFirst()) else { return nil }
            return (ip, port)
        }
        guard let colonIdx = trimmed.lastIndex(of: ":") else { return nil }
        let ip = String(trimmed[..<colonIdx])
        guard let port = Int(trimmed[trimmed.index(after: colonIdx)...]) else { return nil }
        return (ip, port)
    }

    private func fetchProcessTraffic() async -> [Int32: (bytesIn: UInt64, bytesOut: UInt64)] {
        let result = await Self.runCommand("/usr/bin/nettop", arguments: ["-P", "-L", "1", "-J", "bytes_in,bytes_out", "-x"], timeout: 4.0)
        guard result.exitCode == 0 else { return [:] }
        var map: [Int32: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
        for line in result.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let cols = line.split(separator: ",", omittingEmptySubsequences: false)
            guard cols.count >= 3 else { continue }
            let proc = String(cols[0])
            guard let dotIdx = proc.lastIndex(of: "."),
                  let pid = Int32(proc[proc.index(after: dotIdx)...]) else { continue }
            let bIn = UInt64(cols[1].trimmingCharacters(in: .whitespaces)) ?? 0
            let bOut = UInt64(cols[2].trimmingCharacters(in: .whitespaces)) ?? 0
            map[pid] = (bytesIn: bIn, bytesOut: bOut)
        }
        return map
    }

    private func getCachedHostnameOrResolveAsync(ip: String) -> String? {
        if let cached = dnsCache[ip] { return cached.isEmpty ? nil : cached }
        if Self.isPrivateOrLocalIP(ip) { dnsCache[ip] = ""; return nil }
        if !dnsInFlight.contains(ip) {
            dnsInFlight.insert(ip)
            Task.detached(priority: .utility) { [weak self] in
                let resolved = Self.blockingReverseDNS(ip: ip)
                await self?.storeDNS(ip: ip, host: resolved)
            }
        }
        return nil
    }

    private func storeDNS(ip: String, host: String?) {
        dnsCache[ip] = host ?? ""
        dnsInFlight.remove(ip)
    }

    nonisolated private static func blockingReverseDNS(ip: String) -> String? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        hints.ai_family = AF_UNSPEC
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(ip, nil, &hints, &res) == 0, let addrInfo = res else { return nil }
        defer { freeaddrinfo(res) }
        var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let st = getnameinfo(addrInfo.pointee.ai_addr, addrInfo.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NAMEREQD)
        return st == 0 ? String(cString: buf) : nil
    }

    nonisolated static func runCommand(_ path: String, arguments: [String], timeout: TimeInterval = 5.0) async -> (stdout: String, stderr: String, exitCode: Int32) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: path)
                proc.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: ("", error.localizedDescription, -1))
                    return
                }

                var outData = Data()
                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                if group.wait(timeout: .now() + timeout) == .timedOut {
                    proc.terminate()
                }
                proc.waitUntilExit()
                continuation.resume(returning: (
                    String(data: outData, encoding: .utf8) ?? "",
                    String(data: errData, encoding: .utf8) ?? "",
                    proc.terminationStatus
                ))
            }
        }
    }

    nonisolated static func runPrivileged(_ command: String) async -> (stdout: String, stderr: String, exitCode: Int32) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        return await runCommand("/usr/bin/osascript", arguments: ["-e", script], timeout: 30.0)
    }
}

// MARK: - Threat Monitor Controller (ObservableObject)

@MainActor
final class ThreatMonitorController: ObservableObject {
    @Published var connections: [OutboundConnectionRecord] = []
    @Published var isScanning: Bool = false
    @Published var isMonitoring: Bool = true
    @Published var refreshInterval: Double = 4.0 {
        didSet { restartTimer() }
    }
    @Published var lastScanDate: Date? = nil
    @Published var lastActionMessage: String? = nil

    @Published var blockedIPs: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(blockedIPs), forKey: "ipks_threat_blocked_ips") }
    }
    @Published var trustedProcesses: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(trustedProcesses), forKey: "ipks_threat_trusted_procs") }
    }
    @Published var threatFeedIPs: Set<String> = [
        "185.220.101.1", "45.155.205.233", "198.51.100.66"
    ] {
        didSet { UserDefaults.standard.set(Array(threatFeedIPs), forKey: "ipks_threat_feed_ips") }
    }
    @Published var threatFeeds: [ThreatFeedItem] = ThreatFeedItem.defaults {
        didSet {
            if let data = try? JSONEncoder().encode(threatFeeds) {
                UserDefaults.standard.set(data, forKey: "ipks_threat_feeds_v27")
            }
        }
    }
    @Published var downloadedFeedIPs: Set<String> = []
    @Published var isUpdatingFeeds: Bool = false
    @Published var persistenceItems: [PersistenceEntry] = []
    @Published var isScanningPersistence: Bool = false
    @Published var autoBlockCriticalThreats: Bool = false {
        didSet { UserDefaults.standard.set(autoBlockCriticalThreats, forKey: "ipks_auto_block_critical") }
    }

    private let scanner = ThreatScannerService()
    private var timer: Timer?
    private var isForeground: Bool = false

    var suspiciousCount: Int { connections.filter { $0.severity == .suspicious }.count }
    var criticalCount: Int { connections.filter { $0.severity == .critical }.count }
    var totalThreatCount: Int { suspiciousCount + criticalCount }
    var suspiciousPersistenceCount: Int { persistenceItems.filter(\.isSuspicious).count }
    var unsignedExternalCount: Int {
        connections.filter { !$0.signatureStatus.isTrustedSignature && !ThreatScannerService.isPrivateOrLocalIP($0.remoteIP) }.count
    }
    var totalOutboundBytes: UInt64 {
        var byPID: [Int32: UInt64] = [:]
        for c in connections { byPID[c.pid] = max(byPID[c.pid] ?? 0, c.bytesOut) }
        return byPID.values.reduce(0, +)
    }

    init() {
        let ud = UserDefaults.standard
        if let saved = ud.stringArray(forKey: "ipks_threat_blocked_ips") { blockedIPs = Set(saved) }
        if let saved = ud.stringArray(forKey: "ipks_threat_trusted_procs") { trustedProcesses = Set(saved) }
        if let saved = ud.stringArray(forKey: "ipks_threat_feed_ips") { threatFeedIPs = Set(saved) }
        autoBlockCriticalThreats = ud.bool(forKey: "ipks_auto_block_critical")
        if let data = ud.data(forKey: "ipks_threat_feeds_v27"),
           let decoded = try? JSONDecoder().decode([ThreatFeedItem].self, from: data),
           !decoded.isEmpty {
            threatFeeds = decoded
        }
        downloadedFeedIPs = ThreatIntelFeedManager.loadCached(for: threatFeeds)

        restartTimer()
        Task {
            await scanPersistence()
        }
    }

    func setForeground(_ active: Bool) {
        guard isForeground != active else { return }
        isForeground = active
        restartTimer()
        if active && isMonitoring {
            let stale = lastScanDate.map { Date().timeIntervalSince($0) >= refreshInterval } ?? true
            if stale {
                Task { await scanNow() }
            }
        }
    }

    func restartTimer() {
        timer?.invalidate()
        timer = nil
        guard isMonitoring else { return }

        let ud = UserDefaults.standard
        let autoKill = ud.bool(forKey: "ipks_antitunnel_autokill")
        let needsBackgroundProtection = autoBlockCriticalThreats || autoKill

        let effectiveInterval: Double
        if isForeground {
            effectiveInterval = max(2.0, refreshInterval)
        } else if needsBackgroundProtection {
            effectiveInterval = max(30.0, refreshInterval)
        } else {
            // Pause heavy lsof/nettop/ps polling when Threats tab is not visible and auto-actions are off
            return
        }

        timer = Timer.scheduledTimer(withTimeInterval: effectiveInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.scanNow()
            }
        }
    }

    func toggleMonitoring() {
        isMonitoring.toggle()
        if isMonitoring {
            restartTimer()
            Task { await scanNow() }
        } else {
            timer?.invalidate()
        }
    }

    func scanNow() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let ud = UserDefaults.standard
        let guardEnabled = ud.object(forKey: "ipks_antitunnel_proc_guard") == nil ? true : ud.bool(forKey: "ipks_antitunnel_proc_guard")
        let autoKill = ud.bool(forKey: "ipks_antitunnel_autokill")
        let allowedVPN = ud.string(forKey: "ipks_antitunnel_vpn_ip") ?? ""

        let combinedFeeds = threatFeedIPs.union(downloadedFeedIPs)
        let scanned = await scanner.scan(
            trustedProcesses: trustedProcesses,
            threatFeedIPs: combinedFeeds,
            blockedIPs: blockedIPs,
            antiTunnelGuardEnabled: guardEnabled,
            allowedVPNServerIP: allowedVPN,
            persistenceItems: persistenceItems
        )
        connections = scanned
        lastScanDate = Date()

        if autoBlockCriticalThreats {
            for conn in scanned where conn.severity == .critical {
                if !blockedIPs.contains(conn.remoteIP),
                   !ThreatScannerService.isPrivateOrLocalIP(conn.remoteIP),
                   !trustedProcesses.contains(conn.processName) {
                    blockedIPs.insert(conn.remoteIP)
                    _ = await applyThreatBlocklistToPF()
                    lastActionMessage = "Auto-blocked critical threat IP \(conn.remoteIP) (\(conn.processName))"
                }
            }
        }

        if guardEnabled && autoKill {
            var killedPIDs = Set<Int32>()
            for conn in scanned {
                guard !trustedProcesses.contains(conn.processName),
                      !trustedProcesses.contains(conn.executablePath),
                      ThreatScannerService.isTunnelBypassProcess(conn.processName, executablePath: conn.executablePath),
                      !killedPIDs.contains(conn.pid) else { continue }
                killedPIDs.insert(conn.pid)
                _ = await ThreatScannerService.runCommand("/bin/kill", arguments: ["-9", "\(conn.pid)"])
                lastActionMessage = "Auto-terminated unauthorized tunnel process: \(conn.processName) (PID \(conn.pid))"
            }
        }
    }

    func blockIP(_ ip: String, l10n: L10n) async {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ThreatScannerService.isValidIP(trimmed) else { return }
        blockedIPs.insert(trimmed)
        let ok = await applyThreatBlocklistToPF()
        lastActionMessage = ok
            ? l10n.t("آدرس \(trimmed) در فایروال مسدود شد.", "Blocked \(trimmed) in macOS Firewall.")
            : l10n.t("آدرس \(trimmed) به لیست مسدود اضافه شد (اعمال PF نیاز به تایید ادمین دارد).", "Added \(trimmed) to blocklist (PF requires admin auth).")
        await scanNow()
    }

    func unblockIP(_ ip: String, l10n: L10n) async {
        blockedIPs.remove(ip)
        _ = await applyThreatBlocklistToPF()
        lastActionMessage = l10n.t("مسدودیت \(ip) برداشته شد.", "Unblocked \(ip).")
        await scanNow()
    }

    /// Loads the blocklist through the privileged helper as anchor
    /// "com.ipkillswitch.full/threats" (block rules only, also kept under a
    /// kill-switch lock). Nothing is written to /tmp.
    private func applyThreatBlocklistToPF() async -> Bool {
        let valid = blockedIPs.filter { ThreatScannerService.isValidIP($0) }.sorted()
        var lines = ["# IPKillSwitch Threat Blocklist"]
        for ip in valid {
            lines.append("block drop out quick to \(ip)")
            lines.append("block drop in quick from \(ip)")
        }
        let rules = lines.joined(separator: "\n") + "\n"
        let res = await Task.detached(priority: .userInitiated) {
            valid.isEmpty ? FirewallController.shared.clearAnchor(.threats)
                          : FirewallController.shared.setAnchor(.threats, rules: rules)
        }.value
        return res.success
    }

    func killProcess(pid: Int32, name: String, l10n: L10n) async {
        let res = await ThreatScannerService.runCommand("/bin/kill", arguments: ["-9", "\(pid)"])
        if res.exitCode == 0 {
            lastActionMessage = l10n.t("پروسس \(name) (PID \(pid)) متوقف شد.", "Terminated \(name) (PID \(pid)).")
        } else {
            let priv = await ThreatScannerService.runPrivileged("/bin/kill -9 \(pid)")
            lastActionMessage = priv.exitCode == 0
                ? l10n.t("پروسس \(name) (PID \(pid)) با دسترسی ادمین متوقف شد.", "Terminated privileged process \(name) (PID \(pid)).")
                : l10n.t("امکان بستن \(name) وجود نداشت.", "Could not terminate \(name).")
        }
        await scanNow()
    }

    func trustProcess(_ name: String, l10n: L10n) async {
        trustedProcesses.insert(name)
        lastActionMessage = l10n.t("برنامه \(name) به لیست مورد اعتماد اضافه شد.", "Marked \(name) as trusted.")
        await scanNow()
    }

    func untrustProcess(_ name: String) async {
        trustedProcesses.remove(name)
        await scanNow()
    }

    func revealInFinder(path: String) {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func updateThreatFeeds(l10n: L10n) async {
        guard !isUpdatingFeeds else { return }
        isUpdatingFeeds = true
        defer { isUpdatingFeeds = false }
        let (updated, combined) = await ThreatIntelFeedManager.update(threatFeeds)
        threatFeeds = updated
        downloadedFeedIPs = combined
        lastActionMessage = l10n.t(
            "فیدهای Threat Intelligence آپدیت شدند (\(combined.count) شاخص فعال).",
            "Threat Intelligence feeds updated (\(combined.count) active indicators)."
        )
        await scanNow()
    }

    func toggleThreatFeed(id: String, enabled: Bool, l10n: L10n) {
        if let idx = threatFeeds.firstIndex(where: { $0.id == id }) {
            threatFeeds[idx].isEnabled = enabled
            downloadedFeedIPs = ThreatIntelFeedManager.loadCached(for: threatFeeds)
            if enabled {
                Task { await updateThreatFeeds(l10n: l10n) }
            }
        }
    }

    func scanPersistence() async {
        guard !isScanningPersistence else { return }
        isScanningPersistence = true
        defer { isScanningPersistence = false }
        persistenceItems = await PersistenceAuditor.scanAll()
    }

    func unloadPersistence(_ item: PersistenceEntry, l10n: L10n) async {
        let (ok, msg) = await PersistenceAuditor.unload(item)
        lastActionMessage = ok
            ? l10n.t("آیتم \(item.label) غیرفعال شد.", "Unloaded \(item.label).")
            : msg
        await scanPersistence()
    }

    func openVirusTotalIP(_ ip: String) {
        if let url = URL(string: "https://www.virustotal.com/gui/ip-address/\(ip)") {
            NSWorkspace.shared.open(url)
        }
    }

    func openVirusTotalHash(_ sha256: String) {
        if let url = URL(string: "https://www.virustotal.com/gui/file/\(sha256)") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAbuseIPDB(_ ip: String) {
        if let url = URL(string: "https://www.abuseipdb.com/check/\(ip)") {
            NSWorkspace.shared.open(url)
        }
    }
}
