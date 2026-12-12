import Foundation

struct PersistedTelemetryPayload: Codable {
    var dailyRecords: [String: DailyTelemetryRecord]
    var behaviorEvents: [SystemBehaviorEvent]
}

@MainActor
final class TelemetryStore {
    let storageURL: URL

    private(set) var dailyRecords: [String: DailyTelemetryRecord] = [:]
    private(set) var behaviorEvents: [SystemBehaviorEvent] = []

    // Anomaly detection hysteresis & cooldown state
    private var consecutiveHighCPU: Int = 0
    private var consecutiveHighRAM: Int = 0
    private var consecutiveNetSpike: Int = 0
    private var lastSwapBytes: UInt64 = 0
    private var lastEventTimeByCategory: [BehaviorCategory: Date] = [:]
    private var lastSaveDate: Date = .distantPast
    private var isDirty: Bool = false

    private let maxDaysRetained = 90
    private let maxBehaviorEvents = 250

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("IPKillSwitch", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageURL = dir.appendingPathComponent("telemetry_history.json")
        loadFromDisk()
        ensureTodayRecordExists()
    }

    var todayRecord: DailyTelemetryRecord {
        let key = DailyTelemetryRecord.todayKey()
        return dailyRecords[key] ?? DailyTelemetryRecord(dateKey: key)
    }

    var sortedDailyRecords: [DailyTelemetryRecord] {
        dailyRecords.values.sorted { $0.dateKey > $1.dateKey }
    }

    func recordsForLast(days: Int) -> [DailyTelemetryRecord] {
        let sorted = dailyRecords.values.sorted { $0.dateKey < $1.dateKey }
        if days <= 0 || sorted.count <= days {
            return sorted
        }
        return Array(sorted.suffix(days))
    }

    func recordSample(
        _ sample: SystemMonitorService.SampleResult,
        topCPUProcess: ProcessResourceInfo?,
        topMemoryProcess: ProcessResourceInfo?
    ) -> [SystemBehaviorEvent] {
        let snap = sample.snapshot
        let key = DailyTelemetryRecord.todayKey(for: snap.timestamp)
        var rec = dailyRecords[key] ?? DailyTelemetryRecord(dateKey: key)

        if sample.elapsedSeconds > 0 {
            rec.downloadBytes &+= sample.deltaRxBytes
            rec.uploadBytes &+= sample.deltaTxBytes
            rec.diskReadBytes &+= sample.deltaDiskReadBytes
            rec.diskWriteBytes &+= sample.deltaDiskWriteBytes
            rec.monitoredSeconds += sample.elapsedSeconds
        }

        rec.sampleCount += 1
        rec.speedSumDownload += snap.downloadBytesPerSec
        rec.speedSumUpload += snap.uploadBytesPerSec
        rec.peakDownloadSpeed = max(rec.peakDownloadSpeed, snap.downloadBytesPerSec)
        rec.peakUploadSpeed = max(rec.peakUploadSpeed, snap.uploadBytesPerSec)

        if snap.downloadBytesPerSec >= 1024 {
            rec.activeDownloadSpeedSum += snap.downloadBytesPerSec
            rec.activeDownloadSamples += 1
        }
        if snap.uploadBytesPerSec >= 1024 {
            rec.activeUploadSpeedSum += snap.uploadBytesPerSec
            rec.activeUploadSamples += 1
        }

        rec.cpuSum += snap.cpuTotalPercent
        rec.cpuPeak = max(rec.cpuPeak, snap.cpuTotalPercent)
        rec.ramPercentSum += snap.ramUsedPercent
        rec.ramPercentPeak = max(rec.ramPercentPeak, snap.ramUsedPercent)

        if snap.thermalState == .serious || snap.thermalState == .critical {
            rec.thermalWarningCount += 1
        }

        // Update hourly bucket
        let hour = Calendar.current.component(.hour, from: snap.timestamp)
        var bucket = rec.hourlyBuckets[hour] ?? HourlyTrafficBucket(hour: hour)
        if sample.elapsedSeconds > 0 {
            bucket.downloadBytes &+= sample.deltaRxBytes
            bucket.uploadBytes &+= sample.deltaTxBytes
        }
        bucket.speedSumDownload += snap.downloadBytesPerSec
        bucket.speedSumUpload += snap.uploadBytesPerSec
        bucket.sampleCount += 1
        rec.hourlyBuckets[hour] = bucket

        // Detect behavioral anomalies
        let newEvents = evaluateAnomalies(
            snapshot: snap,
            topCPUProcess: topCPUProcess,
            topMemoryProcess: topMemoryProcess
        )
        if !newEvents.isEmpty {
            rec.anomalyCount += newEvents.count
            for event in newEvents {
                behaviorEvents.insert(event, at: 0)
            }
            if behaviorEvents.count > maxBehaviorEvents {
                behaviorEvents.removeLast(behaviorEvents.count - maxBehaviorEvents)
            }
        }

        dailyRecords[key] = rec
        pruneOldDaysIfNeeded()
        isDirty = true

        if Date().timeIntervalSince(lastSaveDate) >= 15.0 || !newEvents.isEmpty {
            saveToDisk()
        }

        return newEvents
    }

    private func evaluateAnomalies(
        snapshot: SystemMetricsSnapshot,
        topCPUProcess: ProcessResourceInfo?,
        topMemoryProcess: ProcessResourceInfo?
    ) -> [SystemBehaviorEvent] {
        var events: [SystemBehaviorEvent] = []
        let now = snapshot.timestamp

        func canEmit(_ category: BehaviorCategory, cooldown: TimeInterval) -> Bool {
            if let last = lastEventTimeByCategory[category], now.timeIntervalSince(last) < cooldown {
                return false
            }
            lastEventTimeByCategory[category] = now
            return true
        }

        // 1. Sustained High CPU (> 85% for 3 consecutive samples)
        if snapshot.cpuTotalPercent >= 85.0 {
            consecutiveHighCPU += 1
            if consecutiveHighCPU >= 3 && canEmit(.cpuSpike, cooldown: 120) {
                let procText = topCPUProcess.map { "Top process: \($0.name) (PID \($0.pid), \(String(format: "%.1f%%", $0.cpuPercent)))" } ?? "Sustained high CPU load"
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .cpuSpike,
                    severity: snapshot.cpuTotalPercent >= 95 ? .alert : .warning,
                    title: String(format: "High CPU Usage (%.1f%%)", snapshot.cpuTotalPercent),
                    detail: "\(procText) | Load: \(String(format: "%.2f", snapshot.loadAvg1m))",
                    metricValue: snapshot.cpuTotalPercent,
                    topProcessName: topCPUProcess?.name,
                    topProcessPID: topCPUProcess?.pid
                ))
            }
        } else {
            consecutiveHighCPU = 0
        }

        // 2. High Memory Pressure (> 88% RAM for 3 consecutive samples)
        if snapshot.ramUsedPercent >= 88.0 || snapshot.memoryPressure == .critical {
            consecutiveHighRAM += 1
            if consecutiveHighRAM >= 3 && canEmit(.memoryPressure, cooldown: 180) {
                let procText = topMemoryProcess.map { "Top consumer: \($0.name) (\(TelemetryFormatter.bytes($0.residentBytes)))" } ?? "High system RAM utilization"
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .memoryPressure,
                    severity: .alert,
                    title: String(format: "High Memory Pressure (%.1f%%)", snapshot.ramUsedPercent),
                    detail: "\(TelemetryFormatter.bytes(snapshot.ramUsedBytes)) / \(TelemetryFormatter.bytes(snapshot.ramTotalBytes)) used | \(procText)",
                    metricValue: snapshot.ramUsedPercent,
                    topProcessName: topMemoryProcess?.name,
                    topProcessPID: topMemoryProcess?.pid
                ))
            }
        } else {
            consecutiveHighRAM = 0
        }

        // 3. Swap Surge (> 2 GB and increased by > 256 MB)
        if snapshot.swapUsedBytes >= 2 * 1024 * 1024 * 1024 && lastSwapBytes > 0 && snapshot.swapUsedBytes > lastSwapBytes + (256 * 1024 * 1024) {
            if canEmit(.swapSurge, cooldown: 300) {
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .swapSurge,
                    severity: .warning,
                    title: "Swap Usage Surge (\(TelemetryFormatter.bytes(snapshot.swapUsedBytes)))",
                    detail: "macOS increased swap memory rapidly. Consider closing memory-heavy apps.",
                    metricValue: Double(snapshot.swapUsedBytes),
                    topProcessName: topMemoryProcess?.name,
                    topProcessPID: topMemoryProcess?.pid
                ))
            }
        }
        lastSwapBytes = snapshot.swapUsedBytes

        // 4. Thermal Alert
        if snapshot.thermalState == .serious || snapshot.thermalState == .critical {
            if canEmit(.thermalAlert, cooldown: 180) {
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .thermalAlert,
                    severity: snapshot.thermalState == .critical ? .alert : .warning,
                    title: "Thermal State: \(snapshot.thermalState.rawValue)",
                    detail: "System is experiencing elevated thermals (CPU: \(String(format: "%.1f%%", snapshot.cpuTotalPercent))). Performance may throttle.",
                    metricValue: snapshot.cpuTotalPercent,
                    topProcessName: topCPUProcess?.name,
                    topProcessPID: topCPUProcess?.pid
                ))
            }
        }

        // 5. Sustained Network Spike (> 20 MB/s DL or > 8 MB/s UL for 3 samples)
        if snapshot.downloadBytesPerSec >= 20 * 1024 * 1024 || snapshot.uploadBytesPerSec >= 8 * 1024 * 1024 {
            consecutiveNetSpike += 1
            if consecutiveNetSpike >= 3 && canEmit(.networkSpike, cooldown: 180) {
                let isUpload = snapshot.uploadBytesPerSec >= 8 * 1024 * 1024
                let direction = isUpload ? "Upload" : "Download"
                let rate = isUpload ? snapshot.uploadBytesPerSec : snapshot.downloadBytesPerSec
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .networkSpike,
                    severity: isUpload ? .warning : .info,
                    title: "High \(direction) Throughput (\(TelemetryFormatter.speed(rate)))",
                    detail: "Sustained transfer detected — DL: \(TelemetryFormatter.speed(snapshot.downloadBytesPerSec)), UL: \(TelemetryFormatter.speed(snapshot.uploadBytesPerSec))",
                    metricValue: rate
                ))
            }
        } else {
            consecutiveNetSpike = 0
        }

        // 6. Low Disk Space (< 10% free)
        if snapshot.diskTotalBytes > 0 && snapshot.diskUsedPercent >= 90.0 {
            if canEmit(.diskLow, cooldown: 1800) {
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .diskLow,
                    severity: snapshot.diskUsedPercent >= 95.0 ? .alert : .warning,
                    title: String(format: "Low Disk Space (%.1f%% Used)", snapshot.diskUsedPercent),
                    detail: "Only \(TelemetryFormatter.bytes(snapshot.diskFreeBytes)) remaining on primary volume.",
                    metricValue: snapshot.diskUsedPercent
                ))
            }
        }

        return events
    }

    func resetToday() {
        let key = DailyTelemetryRecord.todayKey()
        dailyRecords[key] = DailyTelemetryRecord(dateKey: key)
        saveToDisk()
    }

    func clearAllHistory() {
        dailyRecords.removeAll()
        behaviorEvents.removeAll()
        ensureTodayRecordExists()
        saveToDisk()
    }

    func clearBehaviorEvents() {
        behaviorEvents.removeAll()
        saveToDisk()
    }

    func exportDailyCSV() -> String {
        var lines = [
            "Date,Download (Bytes),Download,Upload (Bytes),Upload,Total,Avg DL Speed (B/s),Avg UL Speed (B/s),Peak DL Speed (B/s),Peak UL Speed (B/s),Avg CPU (%),Peak CPU (%),Avg RAM (%),Peak RAM (%),Anomalies,Monitored Seconds"
        ]
        for rec in sortedDailyRecords {
            let row = [
                rec.dateKey,
                "\(rec.downloadBytes)",
                "\"\(TelemetryFormatter.bytes(rec.downloadBytes))\"",
                "\(rec.uploadBytes)",
                "\"\(TelemetryFormatter.bytes(rec.uploadBytes))\"",
                "\"\(TelemetryFormatter.bytes(rec.totalNetworkBytes))\"",
                String(format: "%.1f", rec.avgDownloadSpeed),
                String(format: "%.1f", rec.avgUploadSpeed),
                String(format: "%.1f", rec.peakDownloadSpeed),
                String(format: "%.1f", rec.peakUploadSpeed),
                String(format: "%.1f", rec.avgCPUPercent),
                String(format: "%.1f", rec.cpuPeak),
                String(format: "%.1f", rec.avgRAMPercent),
                String(format: "%.1f", rec.ramPercentPeak),
                "\(rec.anomalyCount)",
                String(format: "%.0f", rec.monitoredSeconds)
            ].joined(separator: ",")
            lines.append(row)
        }
        return lines.joined(separator: "\n")
    }

    func saveToDisk() {
        let payload = PersistedTelemetryPayload(
            dailyRecords: dailyRecords,
            behaviorEvents: behaviorEvents
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(payload) {
            try? data.write(to: storageURL, options: [.atomic])
            lastSaveDate = Date()
            isDirty = false
        }
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let payload = try? decoder.decode(PersistedTelemetryPayload.self, from: data) {
            self.dailyRecords = payload.dailyRecords
            self.behaviorEvents = payload.behaviorEvents
        }
    }

    private func ensureTodayRecordExists() {
        let key = DailyTelemetryRecord.todayKey()
        if dailyRecords[key] == nil {
            dailyRecords[key] = DailyTelemetryRecord(dateKey: key)
        }
    }

    private func pruneOldDaysIfNeeded() {
        if dailyRecords.count > maxDaysRetained {
            let sortedKeys = dailyRecords.keys.sorted()
            let toRemove = sortedKeys.prefix(dailyRecords.count - maxDaysRetained)
            for k in toRemove {
                dailyRecords.removeValue(forKey: k)
            }
        }
    }
}
