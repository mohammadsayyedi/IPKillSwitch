import Foundation

enum TrafficCategory: String, CaseIterable, Identifiable {
    case all
    case browsers
    case messengers
    case runners
    case other

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.all, .persian): return "همه"
        case (.all, .english): return "All"
        case (.browsers, .persian): return "مرورگرها"
        case (.browsers, .english): return "Browsers"
        case (.messengers, .persian): return "پیام‌رسان‌ها"
        case (.messengers, .english): return "Messengers"
        case (.runners, .persian): return "رانرها و Dev"
        case (.runners, .english): return "Runners & Dev"
        case (.other, .persian): return "سایر"
        case (.other, .english): return "Other"
        }
    }

    var iconName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .browsers: return "globe"
        case .messengers: return "paperplane.fill"
        case .runners: return "terminal.fill"
        case .other: return "app.fill"
        }
    }
}

struct AppTrafficItem: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var category: TrafficCategory
    var processCount: Int
    var totalBytesIn: UInt64
    var totalBytesOut: UInt64
    var rateInPerSec: Double
    var rateOutPerSec: Double

    var totalBytes: UInt64 { totalBytesIn + totalBytesOut }
    var totalRatePerSec: Double { rateInPerSec + rateOutPerSec }
}

struct TrafficSnapshot: Equatable {
    var items: [AppTrafficItem] = []
    var totalBytesIn: UInt64 = 0
    var totalBytesOut: UInt64 = 0
    var totalRateIn: Double = 0
    var totalRateOut: Double = 0
    var chromeBytesIn: UInt64 = 0
    var chromeBytesOut: UInt64 = 0
    var telegramBytesIn: UInt64 = 0
    var telegramBytesOut: UInt64 = 0
    var runnersBytesIn: UInt64 = 0
    var runnersBytesOut: UInt64 = 0
    var errorMessage: String? = nil
    var timestamp: Date = Date()
}

final class TrafficMonitor {
    private struct RawTotals {
        var bytesIn: UInt64
        var bytesOut: UInt64
        var processCount: Int
    }

    private var previousByGroup: [String: RawTotals] = [:]
    private var baselineByGroup: [String: RawTotals] = [:]
    private var lastSampleDate: Date?
    private let lock = NSLock()

    func resetSessionBaseline() {
        lock.lock()
        baselineByGroup = previousByGroup
        lock.unlock()
    }

    func sample() -> TrafficSnapshot {
        let output = runNettop()
        guard !output.isEmpty else {
            return TrafficSnapshot(errorMessage: "nettop returned no data")
        }

        let lines = output.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2 else {
            if output.lowercased().contains("failed") || output.lowercased().contains("error") {
                return TrafficSnapshot(errorMessage: output.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return TrafficSnapshot()
        }

        // Parse header dynamically to support all macOS versions
        let headerCols = lines[0].components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let inIdx = headerCols.firstIndex(of: "bytes_in") ?? 1
        let outIdx = headerCols.firstIndex(of: "bytes_out") ?? 2
        // Process column is typically the empty header column right before bytes_in
        let procIdx: Int = {
            if inIdx > 0 { return inIdx - 1 }
            return 0
        }()

        var grouped: [String: RawTotals] = [:]

        for line in lines.dropFirst() {
            let cols = line.components(separatedBy: ",")
            guard cols.count > max(procIdx, max(inIdx, outIdx)) else { continue }

            let rawProc = cols[procIdx].trimmingCharacters(in: .whitespaces)
            guard !rawProc.isEmpty else { continue }

            let bytesIn = UInt64(cols[inIdx].trimmingCharacters(in: .whitespaces)) ?? 0
            let bytesOut = UInt64(cols[outIdx].trimmingCharacters(in: .whitespaces)) ?? 0
            if bytesIn == 0 && bytesOut == 0 { continue }

            let procName = stripPID(from: rawProc)
            let groupName = normalizeGroupName(procName)

            if var existing = grouped[groupName] {
                existing.bytesIn += bytesIn
                existing.bytesOut += bytesOut
                existing.processCount += 1
                grouped[groupName] = existing
            } else {
                grouped[groupName] = RawTotals(bytesIn: bytesIn, bytesOut: bytesOut, processCount: 1)
            }
        }

        let now = Date()
        lock.lock()
        let prev = previousByGroup
        let base = baselineByGroup
        let dt = lastSampleDate.map { max(0.5, now.timeIntervalSince($0)) } ?? 2.0
        previousByGroup = grouped
        lastSampleDate = now
        lock.unlock()

        var items: [AppTrafficItem] = []
        var sumIn: UInt64 = 0
        var sumOut: UInt64 = 0
        var sumRateIn: Double = 0
        var sumRateOut: Double = 0

        var chromeIn: UInt64 = 0
        var chromeOut: UInt64 = 0
        var tgIn: UInt64 = 0
        var tgOut: UInt64 = 0
        var runnersIn: UInt64 = 0
        var runnersOut: UInt64 = 0

        for (name, totals) in grouped {
            let baseIn = base[name]?.bytesIn ?? 0
            let baseOut = base[name]?.bytesOut ?? 0
            let displayIn = totals.bytesIn >= baseIn ? (totals.bytesIn - baseIn) : totals.bytesIn
            let displayOut = totals.bytesOut >= baseOut ? (totals.bytesOut - baseOut) : totals.bytesOut

            var rateIn: Double = 0
            var rateOut: Double = 0
            if let old = prev[name] {
                if totals.bytesIn >= old.bytesIn {
                    rateIn = Double(totals.bytesIn - old.bytesIn) / dt
                }
                if totals.bytesOut >= old.bytesOut {
                    rateOut = Double(totals.bytesOut - old.bytesOut) / dt
                }
            }

            let category = classify(groupName: name)
            let item = AppTrafficItem(
                name: name,
                category: category,
                processCount: totals.processCount,
                totalBytesIn: displayIn,
                totalBytesOut: displayOut,
                rateInPerSec: rateIn,
                rateOutPerSec: rateOut
            )
            items.append(item)

            sumIn += displayIn
            sumOut += displayOut
            sumRateIn += rateIn
            sumRateOut += rateOut

            let lower = name.lowercased()
            if lower.contains("chrome") {
                chromeIn += displayIn
                chromeOut += displayOut
            }
            if lower.contains("telegram") {
                tgIn += displayIn
                tgOut += displayOut
            }
            if category == .runners {
                runnersIn += displayIn
                runnersOut += displayOut
            }
        }

        items.sort { $0.totalBytes > $1.totalBytes }

        return TrafficSnapshot(
            items: items,
            totalBytesIn: sumIn,
            totalBytesOut: sumOut,
            totalRateIn: sumRateIn,
            totalRateOut: sumRateOut,
            chromeBytesIn: chromeIn,
            chromeBytesOut: chromeOut,
            telegramBytesIn: tgIn,
            telegramBytesOut: tgOut,
            runnersBytesIn: runnersIn,
            runnersBytesOut: runnersOut,
            errorMessage: nil,
            timestamp: now
        )
    }

    // MARK: - Helpers

    private func stripPID(from raw: String) -> String {
        if let dotIdx = raw.lastIndex(of: ".") {
            let suffix = raw[raw.index(after: dotIdx)...]
            if !suffix.isEmpty && suffix.allSatisfy({ $0.isNumber }) {
                return String(raw[..<dotIdx])
            }
        }
        return raw
    }

    private func normalizeGroupName(_ proc: String) -> String {
        let lower = proc.lowercased()
        if lower.hasPrefix("google chrome") || lower == "chrome" { return "Google Chrome" }
        if lower.contains("telegram") { return "Telegram" }
        if lower.hasPrefix("safari") || lower.contains("com.apple.webkit") { return "Safari" }
        if lower.hasPrefix("firefox") { return "Firefox" }
        if lower.hasPrefix("arc") && lower.contains("helper") { return "Arc" }
        if lower.hasPrefix("brave browser") { return "Brave Browser" }
        if lower.hasPrefix("microsoft edge") { return "Microsoft Edge" }
        if lower.hasPrefix("slack") { return "Slack" }
        if lower.hasPrefix("discord") { return "Discord" }
        if lower.hasPrefix("whatsapp") { return "WhatsApp" }
        if lower.hasPrefix("code helper") || lower == "electron" { return "VS Code / Electron" }
        if lower.hasPrefix("com.docker") || lower.hasPrefix("docker") { return "Docker" }
        if lower.hasPrefix("antigravity") { return "Antigravity" }
        if lower.hasPrefix("cursor") { return "Cursor" }
        return proc
    }

    private func classify(groupName: String) -> TrafficCategory {
        let lower = groupName.lowercased()

        let browsers = ["chrome", "safari", "firefox", "arc", "brave", "edge", "opera", "vivaldi", "webkit"]
        if browsers.contains(where: { lower.contains($0) }) {
            return .browsers
        }

        let messengers = ["telegram", "whatsapp", "slack", "discord", "messages", "signal", "teams", "zoom", "skype", "viber"]
        if messengers.contains(where: { lower.contains($0) }) {
            return .messengers
        }

        let runners = [
            "node", "bun", "deno", "python", "ruby", "go", "cargo", "rustc", "java", "gradle", "mvn",
            "docker", "containerd", "kubectl", "helm", "terraform", "ansible",
            "runner", "worker", "github", "gitlab", "actions", "agent", "daemon",
            "vite", "esbuild", "webpack", "tsx", "npm", "pnpm", "yarn", "uv", "pip",
            "git", "ssh", "scp", "rsync", "curl", "wget", "swift", "xcodebuild", "clang",
            "postgres", "mysqld", "redis", "mongod", "nginx", "caddy", "cloudflared", "ngrok",
            "claude", "codex", "cursor", "antigravity", "vs code", "uvicorn", "gunicorn", "celery"
        ]
        if runners.contains(where: { lower.contains($0) }) {
            return .runners
        }

        return .other
    }

    private func runNettop() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        process.arguments = ["-n", "-P", "-L", "1", "-J", "bytes_in,bytes_out", "-x"]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            process.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8) ?? ""
            if out.isEmpty {
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                return String(data: errData, encoding: .utf8) ?? ""
            }
            return out
        } catch {
            return ""
        }
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let b = Double(bytes)
        if b < 1024 { return "\(bytes) B" }
        if b < 1024 * 1024 { return String(format: "%.1f KB", b / 1024) }
        if b < 1024 * 1024 * 1024 { return String(format: "%.2f MB", b / (1024 * 1024)) }
        return String(format: "%.2f GB", b / (1024 * 1024 * 1024))
    }

    static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 { return String(format: "%.0f B/s", bytesPerSec) }
        if bytesPerSec < 1024 * 1024 { return String(format: "%.1f KB/s", bytesPerSec / 1024) }
        return String(format: "%.2f MB/s", bytesPerSec / (1024 * 1024))
    }
}
