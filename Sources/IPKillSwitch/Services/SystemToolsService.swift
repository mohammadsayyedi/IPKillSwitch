import Foundation
import Darwin
import AppKit
import IOKit.ps

final class SystemToolsService {
    private var prevCPUTicks: (user: UInt64, sys: UInt64, idle: UInt64, nice: UInt64)? = nil

    // MARK: - System Health (CPU / RAM / Battery)

    func readSystemHealth() -> SystemHealthInfo {
        let cpu = readCPUUsagePercent()
        let mem = readMemoryGB()
        let batt = readBatteryInfo()
        return SystemHealthInfo(
            cpuUsagePercent: cpu,
            memoryUsedGB: mem.used,
            memoryTotalGB: mem.total,
            batteryPercent: batt.percent,
            isCharging: batt.charging
        )
    }

    private func readCPUUsagePercent() -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var loadInfo = host_cpu_load_info_data_t()
        let result = withUnsafeMutablePointer(to: &loadInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        let user = UInt64(loadInfo.cpu_ticks.0)
        let sys = UInt64(loadInfo.cpu_ticks.1)
        let idle = UInt64(loadInfo.cpu_ticks.2)
        let nice = UInt64(loadInfo.cpu_ticks.3)

        defer { prevCPUTicks = (user, sys, idle, nice) }

        guard let prev = prevCPUTicks else { return 0 }
        let dUser = user >= prev.user ? user - prev.user : 0
        let dSys = sys >= prev.sys ? sys - prev.sys : 0
        let dIdle = idle >= prev.idle ? idle - prev.idle : 0
        let dNice = nice >= prev.nice ? nice - prev.nice : 0
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return 0 }
        return min(100.0, (Double(dUser + dSys + dNice) / Double(total)) * 100.0)
    }

    private func readMemoryGB() -> (used: Double, total: Double) {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes / 1_073_741_824.0

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, totalGB) }

        let pageSize = Double(vm_kernel_page_size)
        let active = Double(stats.active_count) * pageSize
        let wired = Double(stats.wire_count) * pageSize
        let compressed = Double(stats.compressor_page_count) * pageSize
        let usedGB = (active + wired + compressed) / 1_073_741_824.0
        return (min(usedGB, totalGB), totalGB)
    }

    private func readBatteryInfo() -> (percent: Int?, charging: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            return (nil, false)
        }
        for ps in list {
            if let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
               let current = desc[kIOPSCurrentCapacityKey as String] as? Int,
               let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int,
               maxCap > 0 {
                let pct = Int((Double(current) / Double(maxCap) * 100.0).rounded())
                let isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
                return (pct, isCharging)
            }
        }
        return (nil, false)
    }

    // MARK: - Wi-Fi SSID Detection

    static func detectCurrentWiFiSSID() async -> String? {
        for iface in ["en0", "en1"] {
            let res = await ShellRunner.run("/usr/sbin/networksetup", arguments: ["-getairportnetwork", iface], timeout: 2.5)
            if res.exitCode == 0,
               let range = res.stdout.range(of: "Current Wi-Fi Network:") {
                let ssid = res.stdout[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !ssid.isEmpty {
                    return ssid
                }
            }
        }
        // Fallback via ipconfig getsummary en0 (works on newer macOS where SSID may be listed there)
        let summary = await ShellRunner.run("/usr/sbin/ipconfig", arguments: ["getsummary", "en0"], timeout: 2.5)
        if summary.exitCode == 0 {
            for line in summary.stdout.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("SSID : ") {
                    let ssid = String(trimmed.dropFirst("SSID : ".count)).trimmingCharacters(in: .whitespaces)
                    if !ssid.isEmpty && ssid != "<redacted>" {
                        return ssid
                    }
                }
            }
        }
        return nil
    }

    // MARK: - DNS Switcher

    static func applyDNSPreset(_ preset: DNSPreset) async -> Result<String, Error> {
        let servicesRes = await ShellRunner.run("/usr/sbin/networksetup", arguments: ["-listallnetworkservices"], timeout: 3.0)
        var targetService = "Wi-Fi"
        if servicesRes.exitCode == 0 {
            let lines = servicesRes.stdout
                .split(separator: "\n")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !$0.hasPrefix("An asterisk") && !$0.hasPrefix("*") }
            if lines.contains("Wi-Fi") {
                targetService = "Wi-Fi"
            } else if let first = lines.first {
                targetService = first
            }
        }

        let serversArg = preset.servers.joined(separator: " ")
        let safeService = targetService.replacingOccurrences(of: "\"", with: "")
        let cmd = "/usr/sbin/networksetup -setdnsservers \"\(safeService)\" \(serversArg) && /usr/bin/dscacheutil -flushcache"
        let res = await ShellRunner.runPrivileged(cmd)
        if res.exitCode == 0 {
            return .success("DNS switched to \(preset.displayName) on \(safeService).")
        } else {
            let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(NSError(
                domain: "IPKillSwitch.DNS",
                code: Int(res.exitCode),
                userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "DNS change cancelled or failed." : msg]
            ))
        }
    }

    // MARK: - Service Reachability / Ping Matrix

    static let defaultPingTargets: [(name: String, host: String)] = [
        ("Cloudflare", "1.1.1.1"),
        ("Google", "8.8.8.8"),
        ("GitHub", "github.com"),
        ("Apple", "apple.com"),
        ("Open-Meteo", "api.open-meteo.com")
    ]

    static func runPingMatrix(customHosts: [String]) async -> [PingTargetResult] {
        var targets: [(name: String, host: String, isCustom: Bool)] = defaultPingTargets.map { ($0.name, $0.host, false) }
        for host in customHosts {
            let clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                targets.append((clean, clean, true))
            }
        }

        var results: [PingTargetResult] = []
        await withTaskGroup(of: PingTargetResult.self) { group in
            for target in targets {
                group.addTask {
                    let ms = await pingSingleHost(target.host)
                    return PingTargetResult(
                        id: target.host,
                        name: target.name,
                        host: target.host,
                        latencyMs: ms,
                        isReachable: ms != nil,
                        checkedAt: Date(),
                        isCustom: target.isCustom
                    )
                }
            }
            for await item in group {
                results.append(item)
            }
        }

        // Preserve target order
        let order = Dictionary(uniqueKeysWithValues: targets.enumerated().map { ($0.element.host, $0.offset) })
        return results.sorted { (order[$0.host] ?? 999) < (order[$1.host] ?? 999) }
    }

    private static func pingSingleHost(_ host: String) async -> Double? {
        let res = await ShellRunner.run("/sbin/ping", arguments: ["-c", "1", "-t", "2", host], timeout: 3.0)
        if res.exitCode == 0, let range = res.stdout.range(of: "time=") {
            let tail = res.stdout[range.upperBound...]
            let numStr = tail.prefix { $0.isNumber || $0 == "." }
            if let ms = Double(numStr) {
                return ms
            }
        }
        // Fallback: HTTPS HEAD latency probe (works even when ICMP is blocked by VPN/firewall)
        if let url = URL(string: "https://\(host)") {
            var req = URLRequest(url: url)
            req.httpMethod = "HEAD"
            req.timeoutInterval = 3.0
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let start = Date()
            if let (_, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, (200...499).contains(http.statusCode) {
                return Date().timeIntervalSince(start) * 1000.0
            }
        }
        return nil
    }

    // MARK: - App Auto-Quit on VPN Drop

    @MainActor
    static func quitApps(named appNames: [String]) -> [String] {
        let targets = Set(appNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        guard !targets.isEmpty else { return [] }

        var terminated: [String] = []
        for app in NSWorkspace.shared.runningApplications {
            let locName = (app.localizedName ?? "").lowercased()
            let bundleName = (app.bundleURL?.deletingPathExtension().lastPathComponent ?? "").lowercased()
            if targets.contains(locName) || targets.contains(bundleName) {
                let display = app.localizedName ?? bundleName
                if !app.terminate() {
                    app.forceTerminate()
                }
                terminated.append(display)
            }
        }
        return terminated
    }
}
