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

    static func analyze(
        processName: String,
        executablePath: String,
        remoteIP: String,
        remotePort: Int,
        remoteHostname: String?,
        protocolType: String,
        bytesOut: UInt64,
        bytesIn: UInt64,
        signatureStatus: CodeSignatureStatus,
        beaconCount: Int,
        trustedProcesses: Set<String>,
        threatFeedIPs: Set<String>,
        blockedIPs: Set<String>
    ) -> ThreatAssessment {
        // User explicitly trusted this process name or executable path
        if trustedProcesses.contains(processName) || trustedProcesses.contains(executablePath) {
            return ThreatAssessment(
                score: 0,
                level: .safe,
                reasons: [
                    ThreatReason(title: "Trusted Process", detail: "Explicitly allowlisted by user.", points: 0)
                ]
            )
        }

        let isLocal = isPrivateOrLocalIP(remoteIP)
        var score = 0
        var reasons: [ThreatReason] = []

        // 1. Known Threat Intelligence / Blocked IP
        if threatFeedIPs.contains(remoteIP) || blockedIPs.contains(remoteIP) {
            score += 55
            reasons.append(ThreatReason(
                title: "Blocklisted / Known Threat IP",
                detail: "\(remoteIP) matches your threat intelligence or blocklist.",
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

        // 4. Suspicious / Malware / C2 Ports
        if let portReason = suspiciousPorts[remotePort] {
            let pts = (remotePort == 4444 || remotePort == 31337 || remotePort == 1337 || remotePort == 6667) ? 35 : 20
            score += pts
            reasons.append(ThreatReason(
                title: "Suspicious Remote Port (\(remotePort))",
                detail: portReason,
                points: pts
            ))
        }

        // 5. Living-off-the-Land (LOLBin) External Connections
        if !isLocal && lolbinNames.contains(processName.lowercased()) {
            score += 20
            reasons.append(ThreatReason(
                title: "CLI / Script Tool Making External Connection",
                detail: "\(processName) is communicating with external IP \(remoteIP):\(remotePort).",
                points: 20
            ))
        }

        // 6. Data Exfiltration Heuristic (High Outbound Volume / Upload-Heavy Ratio)
        let fiveMB: UInt64 = 5 * 1024 * 1024
        let oneMB: UInt64 = 1024 * 1024
        if !isLocal && !expectedHighUploadProcesses.contains(processName) {
            if bytesOut >= fiveMB && bytesOut > bytesIn * 2 {
                score += 30
                let formatted = ByteCountFormatter.string(fromByteCount: Int64(bytesOut), countStyle: .binary)
                reasons.append(ThreatReason(
                    title: "Potential Data Exfiltration (High Upload)",
                    detail: "Sent \(formatted) outbound with upload-heavy ratio from a non-browser process.",
                    points: 30
                ))
            } else if bytesOut >= oneMB && !signatureStatus.isTrustedSignature {
                score += 20
                let formatted = ByteCountFormatter.string(fromByteCount: Int64(bytesOut), countStyle: .binary)
                reasons.append(ThreatReason(
                    title: "Untrusted Process Uploading Data",
                    detail: "Untrusted binary transmitted \(formatted) to \(remoteIP).",
                    points: 20
                ))
            }
        }

        // 7. Bot-like Beaconing Pattern
        if !isLocal && beaconCount >= 8 && !signatureStatus.isTrustedSignature {
            score += 20
            reasons.append(ThreatReason(
                title: "Repeated Periodic Connections (Beaconing)",
                detail: "Observed \(beaconCount) repeated outbound intervals to \(remoteIP), common in bot/C2 traffic.",
                points: 20
            ))
        }

        // 8. Unencrypted Plaintext HTTP on Non-Local Traffic
        if !isLocal && remotePort == 80 && protocolType == "TCP" {
            score += 10
            reasons.append(ThreatReason(
                title: "Unencrypted Plaintext Traffic (HTTP:80)",
                detail: "Data transmitted over port 80 without TLS encryption.",
                points: 10
            ))
        }

        // 9. Raw IP connection with no reverse DNS for untrusted process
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
