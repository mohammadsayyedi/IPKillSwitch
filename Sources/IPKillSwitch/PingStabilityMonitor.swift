import Foundation

struct PingStabilitySample: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let latencyMs: Double? // nil = packet lost / timeout
    let host: String

    var isLost: Bool { latencyMs == nil }
}

struct PingStabilityStats: Equatable {
    var currentLatencyMs: Double?
    var avgLatencyMs: Double?
    var minLatencyMs: Double?
    var maxLatencyMs: Double?
    var jitterMs: Double?
    var packetLossPercent: Double
    var uptimePercent: Double
    var totalProbes: Int
    var lostProbes: Int

    static let empty = PingStabilityStats(
        currentLatencyMs: nil,
        avgLatencyMs: nil,
        minLatencyMs: nil,
        maxLatencyMs: nil,
        jitterMs: nil,
        packetLossPercent: 0,
        uptimePercent: 100,
        totalProbes: 0,
        lostProbes: 0
    )

    static func compute(samples: [PingStabilitySample], totalProbes: Int, lostProbes: Int) -> PingStabilityStats {
        guard !samples.isEmpty || totalProbes > 0 else { return .empty }

        let latencies = samples.compactMap(\.latencyMs)
        let current = samples.last?.latencyMs
        let avg = latencies.isEmpty ? nil : latencies.reduce(0, +) / Double(latencies.count)
        let minVal = latencies.min()
        let maxVal = latencies.max()

        var jitter: Double? = nil
        if latencies.count >= 2 {
            var diffs: Double = 0
            for i in 1..<latencies.count {
                diffs += abs(latencies[i] - latencies[i - 1])
            }
            jitter = diffs / Double(latencies.count - 1)
        }

        let denom = max(1, totalProbes)
        let lossPct = (Double(lostProbes) / Double(denom)) * 100.0
        let uptimePct = max(0.0, min(100.0, 100.0 - lossPct))

        return PingStabilityStats(
            currentLatencyMs: current,
            avgLatencyMs: avg,
            minLatencyMs: minVal,
            maxLatencyMs: maxVal,
            jitterMs: jitter,
            packetLossPercent: lossPct,
            uptimePercent: uptimePct,
            totalProbes: totalProbes,
            lostProbes: lostProbes
        )
    }
}

final class PingStabilityMonitor {
    static let presetHosts = ["1.1.1.1", "8.8.8.8", "9.9.9.9"]

    func probe(host: String) -> PingStabilitySample {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = trimmed.isEmpty ? "1.1.1.1" : trimmed
        let latency = runICMPPing(host: target)
        return PingStabilitySample(timestamp: Date(), latencyMs: latency, host: target)
    }

    private func runICMPPing(host: String) -> Double? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/sbin/ping")
        // -c 1: send 1 packet, -t 2: 2 second timeout on macOS, -n: numeric output
        process.arguments = ["-c", "1", "-t", "2", "-n", host]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            guard let output = String(data: data, encoding: .utf8) else { return nil }
            return parsePingLatencyMs(from: output)
        } catch {
            return nil
        }
    }

    private func parsePingLatencyMs(from output: String) -> Double? {
        // Example macOS output:
        // 64 bytes from 1.1.1.1: icmp_seq=0 ttl=57 time=34.512 ms
        guard let range = output.range(of: "time=") else { return nil }
        let after = output[range.upperBound...]
        let token = after.prefix { $0.isNumber || $0 == "." }
        return Double(token)
    }
}
