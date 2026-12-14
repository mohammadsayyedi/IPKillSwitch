import Foundation

struct ThreatAssessment {
    let score: Int
    let level: ThreatLevel
    let reasons: [ThreatReason]
}

enum ThreatAnalyzer {
    /// Ports commonly associated with RATs, reverse shells, IRC botnets, C2 servers, or unencrypted exfiltration.
    static let suspiciousPorts: [Int: String] = [
        4444: "Metasploit / Reverse Shell default port",
        1337: "Common backdoor / C2 port",
        31337: "Classic Trojan / Back Orifice port",
        6667: "IRC Botnet C2 port",
        6668: "IRC Botnet C2 port",
        6697: "IRC-over-TLS C2 port",
        5555: "Common RAT / ADB exploit port",
        9001: "Tor / C2 relay port",
        9050: "Tor SOCKS proxy port",
        8081: "Common malware C2 / proxy port",
        2323: "Telnet botnet port",
        23: "Unencrypted Telnet",
        21: "Unencrypted FTP",
        3389: "Remote Desktop (RDP)"
    ]

    /// Suspicious execution paths often used by droppers, trojans, or temporary scripts.
    static let suspiciousPathPrefixes: [String] = [
        "/tmp/",
        "/private/tmp/",
        "/var/tmp/",
        "/private/var/tmp/",
        "/Users/Shared/"
    ]

    /// High-volume browsers or known cloud sync tools that legitimately send large outbound traffic.
    static let expectedHighUploadProcesses: Set<String> = [
        "Safari", "Google Chrome", "Google Chrome Helper", "Firefox", "Arc", "Brave Browser",
        "Microsoft Edge", "Dropbox", "OneDrive", "Google Drive", "cloudd", "nsurlsessiond",
        "Zoom", "zoom.us", "Slack", "Discord", "Telegram", "WhatsApp", "FaceTime", "avconferenced"
    ]

    /// Scripting/living-off-the-land binaries that attackers abuse for data exfiltration or reverse shells.
    static let lolbinNames: Set<String> = [
        "curl", "wget", "nc", "ncat", "netcat", "python", "python3", "perl", "ruby",
        "osascript", "bash", "sh", "zsh", "php", "socat", "ssh", "scp", "rsync"
    ]

    /// Suspicious command-line patterns frequently used in reverse shells or staged payload downloads.
    static let suspiciousCmdPatterns: [(pattern: String, description: String)] = [
        ("/dev/tcp/", "Bash TCP reverse shell redirection"),
        ("base64 -d", "Base64-decoded payload execution"),
        ("base64 --decode", "Base64-decoded payload execution"),
        ("curl ", "Direct curl execution in command line"),
        ("nc -e", "Netcat reverse shell (-e)"),
        ("mkfifo", "Named pipe reverse shell pattern"),
        ("python -c", "Inline Python one-liner execution"),
        ("python3 -c", "Inline Python3 one-liner execution"),
        ("osascript -e", "Inline AppleScript execution")
    ]

    static func isPrivateOrLocalIP(_ ip: String) -> Bool {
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

    static func matchesIndicatorSet(ip: String, exactSet: Set<String>, cidrList: [String]) -> String? {
        if exactSet.contains(ip) { return ip }
        for cidr in cidrList {
            if FirewallManager.ipMatchesCIDR(ip: ip, cidr: cidr) {
                return cidr
            }
        }
        return nil
    }

    static func analyze(
        processName: String,
        executablePath: String,
        remoteIP: String,
        remotePort: Int,
        remoteHostname: String?,
        protocolType: String,
        bytesOut: UInt64,
        bytesIn: UInt64,
        bytesOutPerSec: Double,
        signatureStatus: CodeSignatureStatus,
        forensics: ProcessForensicInfo?,
        beaconCount: Int,
        trustedProcesses: Set<String>,
        appRule: AppFirewallRule?,
        threatExactIPs: Set<String>,
        threatCIDRs: [String],
        blockedExactIPs: Set<String>,
        blockedCIDRs: [String]
    ) -> ThreatAssessment {
        // Per-App explicit ALLOW or User trusted list
        if appRule?.action == .allow || trustedProcesses.contains(processName) || trustedProcesses.contains(executablePath) {
            return ThreatAssessment(
                score: 0,
                level: .safe,
                reasons: [
                    ThreatReason(title: "Trusted / Allowed App", detail: "Explicitly allowed by your Per-App policy or allowlist.", points: 0)
                ]
            )
        }

        let isLocal = isPrivateOrLocalIP(remoteIP)
        var score = 0
        var reasons: [ThreatReason] = []

        // 0. Per-App Firewall Block Policy Violation
        if appRule?.action == .block {
            score += 65
            reasons.append(ThreatReason(
                title: "Blocked by Per-App Firewall Rule",
                detail: "\(processName) is blocked by your Per-App policy and attempted outbound communication.",
                points: 65
            ))
        }

        // 1. Known Threat Intelligence / Blocked IP or CIDR
        if let matchedBlock = matchesIndicatorSet(ip: remoteIP, exactSet: blockedExactIPs, cidrList: blockedCIDRs) {
            score += 55
            reasons.append(ThreatReason(
                title: "Matched Active Blocklist (\(matchedBlock))",
                detail: "\(remoteIP) matches your active PF blocklist.",
                points: 55
            ))
        } else if let matchedThreat = matchesIndicatorSet(ip: remoteIP, exactSet: threatExactIPs, cidrList: threatCIDRs) {
            score += 55
            reasons.append(ThreatReason(
                title: "Threat Intelligence Match (\(matchedThreat))",
                detail: "\(remoteIP) appears in Threat Intelligence feeds (C2 / Compromised / DROP).",
                points: 55
            ))
        }

        // 2. Code Signature Analysis
        switch signatureStatus {
        case .invalid:
            score += 45
            reasons.append(ThreatReason(
                title: "Invalid / Tampered Code Signature",
                detail: "Binary signature failed verification — strong indicator of tampering or malware.",
                points: 45
            ))
        case .unsigned:
            let pts = isLocal ? 15 : 35
            score += pts
            reasons.append(ThreatReason(
                title: "Unsigned Binary Sending Outbound Traffic",
                detail: "Process has no valid Apple or Developer code signature.",
                points: pts
            ))
        case .adHoc:
            if !isLocal {
                score += 20
                reasons.append(ThreatReason(
                    title: "Ad-Hoc Signed Binary",
                    detail: "Binary is locally/ad-hoc signed rather than notarized by an identified developer.",
                    points: 20
                ))
            }
        case .appleSigned, .developerSigned, .unknown:
            break
        }

        // 3. Suspicious Execution Path
        let lowerPath = executablePath.lowercased()
        if suspiciousPathPrefixes.contains(where: { executablePath.hasPrefix($0) }) {
            score += 35
            reasons.append(ThreatReason(
                title: "Executed from Temporary / Shared Directory",
                detail: "Path: \(executablePath). Droppers and trojans frequently run from temp folders.",
                points: 35
            ))
        } else if executablePath.contains("/.") && !executablePath.contains("/.Trash") {
            score += 25
            reasons.append(ThreatReason(
                title: "Executed from Hidden Directory",
                detail: "Binary runs from a hidden dot-folder (\(executablePath)).",
                points: 25
            ))
        } else if lowerPath.contains("/downloads/") {
            score += 20
            reasons.append(ThreatReason(
                title: "Executed Directly from Downloads",
                detail: "Uninstalled binary running directly from Downloads folder.",
                points: 20
            ))
        }

        // 4. Suspicious Command-Line & Persistence Forensics
        if let f = forensics {
            let lowerCmd = f.commandLine.lowercased()
            if !isLocal {
                for item in suspiciousCmdPatterns where lowerCmd.contains(item.pattern) {
                    // Avoid flagging normal curl if already covered by LOLBin unless chained
                    if item.pattern == "curl " && !lowerCmd.contains("|") && !lowerCmd.contains("-d ") && !lowerCmd.contains("--data") {
                        continue
                    }
                    score += 25
                    reasons.append(ThreatReason(
                        title: "Suspicious Command-Line Pattern",
                        detail: "\(item.description): \(String(f.commandLine.prefix(100)))",
                        points: 25
                    ))
                    break
                }
            }
            if f.hasPersistence && !signatureStatus.isTrustedSignature {
                score += 25
                let plistName = URL(fileURLWithPath: f.persistencePaths.first ?? "").lastPathComponent
                reasons.append(ThreatReason(
                    title: "Untrusted Binary Registered for Boot Persistence",
                    detail: "Found in macOS LaunchAgents/LaunchDaemons (\(plistName)).",
                    points: 25
                ))
            }
        }

        // 5. Suspicious / Malware / C2 Ports
        if let portReason = suspiciousPorts[remotePort] {
            let pts = (remotePort == 4444 || remotePort == 31337 || remotePort == 1337 || remotePort == 6667) ? 35 : 20
            score += pts
            reasons.append(ThreatReason(
                title: "Suspicious Remote Port (\(remotePort))",
                detail: portReason,
                points: pts
            ))
        }

        // 6. Living-off-the-Land (LOLBin) External Connections
        if !isLocal && lolbinNames.contains(processName.lowercased()) {
            score += 20
            reasons.append(ThreatReason(
                title: "CLI / Script Tool Making External Connection",
                detail: "\(processName) is communicating with external IP \(remoteIP):\(remotePort).",
                points: 20
            ))
        }

        // 7. Real-Time & Cumulative Data Exfiltration Heuristic
        let fiveMB: UInt64 = 5 * 1024 * 1024
        let oneMB: UInt64 = 1024 * 1024
        let highRateBytesPerSec: Double = 250 * 1024 // 250 KB/s sustained upload
        if !isLocal && !expectedHighUploadProcesses.contains(processName) {
            if bytesOutPerSec >= highRateBytesPerSec && !signatureStatus.isTrustedSignature {
                score += 30
                reasons.append(ThreatReason(
                    title: "Active High-Speed Outbound Exfiltration",
                    detail: "Untrusted process actively uploading at \(NetworkConnection.formatRate(bytesOutPerSec)).",
                    points: 30
                ))
            } else if bytesOut >= fiveMB && bytesOut > bytesIn * 2 {
                score += 25
                let formatted = ByteCountFormatter.string(fromByteCount: Int64(bytesOut), countStyle: .binary)
                reasons.append(ThreatReason(
                    title: "Potential Data Exfiltration (High Upload)",
                    detail: "Sent \(formatted) outbound with upload-heavy ratio from a non-browser process.",
                    points: 25
                ))
            } else if bytesOut >= oneMB && !signatureStatus.isTrustedSignature {
                score += 15
                let formatted = ByteCountFormatter.string(fromByteCount: Int64(bytesOut), countStyle: .binary)
                reasons.append(ThreatReason(
                    title: "Untrusted Process Uploading Data",
                    detail: "Untrusted binary transmitted \(formatted) to \(remoteIP).",
                    points: 15
                ))
            }
        }

        // 8. Bot-like Periodic Reconnection (Beaconing)
        if !isLocal && beaconCount >= 5 && !signatureStatus.isTrustedSignature {
            score += 25
            reasons.append(ThreatReason(
                title: "Periodic Reconnection Pattern (Beaconing)",
                detail: "Observed \(beaconCount) distinct reconnection cycles to \(remoteIP), typical of C2 bots.",
                points: 25
            ))
        }

        // 9. Unencrypted Plaintext HTTP on Non-Local Traffic
        if !isLocal && remotePort == 80 && protocolType == "TCP" {
            score += 10
            reasons.append(ThreatReason(
                title: "Unencrypted Plaintext Traffic (HTTP:80)",
                detail: "Data transmitted over port 80 without TLS encryption.",
                points: 10
            ))
        }

        // 10. Raw IP connection with no reverse DNS for untrusted process
        if !isLocal && (remoteHostname == nil || remoteHostname == remoteIP) && !signatureStatus.isTrustedSignature {
            score += 10
            reasons.append(ThreatReason(
                title: "Direct IP Connection (No Reverse DNS)",
                detail: "Untrusted process connects directly to \(remoteIP) without a resolved hostname.",
                points: 10
            ))
        }

        let clampedScore = min(100, score)
        let level: ThreatLevel
        switch clampedScore {
        case 60...100: level = .critical
        case 30..<60: level = .suspicious
        case 10..<30: level = .low
        default: level = .safe
        }

        return ThreatAssessment(score: clampedScore, level: level, reasons: reasons)
    }
}
