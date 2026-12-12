import Foundation
import SwiftUI

enum MemoryPressureLevel: String, Codable {
    case normal = "Normal"
    case warning = "Warning"
    case critical = "Critical"

    var color: Color {
        switch self {
        case .normal: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }
}

enum ThermalLevel: String, Codable {
    case nominal = "Nominal"
    case fair = "Fair"
    case serious = "Serious"
    case critical = "Critical"

    var color: Color {
        switch self {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        }
    }

    var icon: String {
        switch self {
        case .nominal: return "thermometer.low"
        case .fair: return "thermometer.medium"
        case .serious: return "thermometer.high"
        case .critical: return "flame.fill"
        }
    }
}

struct SystemMetricsSnapshot: Identifiable {
    let id = UUID()
    let timestamp: Date

    // Network
    let downloadBytesPerSec: Double
    let uploadBytesPerSec: Double
    let totalInterfaceRxBytes: UInt64
    let totalInterfaceTxBytes: UInt64

    // CPU
    let cpuTotalPercent: Double
    let cpuUserPercent: Double
    let cpuSystemPercent: Double
    let cpuIdlePercent: Double
    let cpuCoreCount: Int
    let loadAvg1m: Double
    let loadAvg5m: Double
    let loadAvg15m: Double

    // Memory
    let ramTotalBytes: UInt64
    let ramUsedBytes: UInt64
    let ramAppBytes: UInt64
    let ramWiredBytes: UInt64
    let ramCompressedBytes: UInt64
    let ramFreeBytes: UInt64
    let ramUsedPercent: Double
    let swapUsedBytes: UInt64
    let swapTotalBytes: UInt64
    let memoryPressure: MemoryPressureLevel

    // Disk
    let diskTotalBytes: UInt64
    let diskUsedBytes: UInt64
    let diskFreeBytes: UInt64
    let diskUsedPercent: Double
    let diskReadBytesPerSec: Double
    let diskWriteBytesPerSec: Double

    // Power & Thermal
    let thermalState: ThermalLevel
    let batteryPercent: Int?
    let isCharging: Bool
    let powerSource: String
    let uptimeSeconds: TimeInterval

    static let empty = SystemMetricsSnapshot(
        timestamp: Date(),
        downloadBytesPerSec: 0,
        uploadBytesPerSec: 0,
        totalInterfaceRxBytes: 0,
        totalInterfaceTxBytes: 0,
        cpuTotalPercent: 0,
        cpuUserPercent: 0,
        cpuSystemPercent: 0,
        cpuIdlePercent: 100,
        cpuCoreCount: ProcessInfo.processInfo.activeProcessorCount,
        loadAvg1m: 0,
        loadAvg5m: 0,
        loadAvg15m: 0,
        ramTotalBytes: ProcessInfo.processInfo.physicalMemory,
        ramUsedBytes: 0,
        ramAppBytes: 0,
        ramWiredBytes: 0,
        ramCompressedBytes: 0,
        ramFreeBytes: ProcessInfo.processInfo.physicalMemory,
        ramUsedPercent: 0,
        swapUsedBytes: 0,
        swapTotalBytes: 0,
        memoryPressure: .normal,
        diskTotalBytes: 0,
        diskUsedBytes: 0,
        diskFreeBytes: 0,
        diskUsedPercent: 0,
        diskReadBytesPerSec: 0,
        diskWriteBytesPerSec: 0,
        thermalState: .nominal,
        batteryPercent: nil,
        isCharging: false,
        powerSource: "AC Power",
        uptimeSeconds: ProcessInfo.processInfo.systemUptime
    )
}

struct ProcessResourceInfo: Identifiable, Hashable {
    let id: Int32
    let pid: Int32
    let name: String
    let cpuPercent: Double
    let memoryPercent: Double
    let residentBytes: UInt64
}

struct HourlyTrafficBucket: Codable, Identifiable {
    var id: Int { hour }
    let hour: Int // 0...23
    var downloadBytes: UInt64 = 0
    var uploadBytes: UInt64 = 0
    var speedSumDownload: Double = 0
    var speedSumUpload: Double = 0
    var sampleCount: Int = 0

    var avgDownloadSpeed: Double {
        sampleCount > 0 ? speedSumDownload / Double(sampleCount) : 0
    }

    var avgUploadSpeed: Double {
        sampleCount > 0 ? speedSumUpload / Double(sampleCount) : 0
    }
}

struct DailyTelemetryRecord: Codable, Identifiable {
    var id: String { dateKey }
    let dateKey: String // "YYYY-MM-DD"

    // Network volume & speed
    var downloadBytes: UInt64 = 0
    var uploadBytes: UInt64 = 0
    var peakDownloadSpeed: Double = 0
    var peakUploadSpeed: Double = 0
    var speedSumDownload: Double = 0
    var speedSumUpload: Double = 0
    var activeDownloadSpeedSum: Double = 0
    var activeDownloadSamples: Int = 0
    var activeUploadSpeedSum: Double = 0
    var activeUploadSamples: Int = 0
    var monitoredSeconds: Double = 0
    var sampleCount: Int = 0

    // Infrastructure daily aggregates
    var cpuSum: Double = 0
    var cpuPeak: Double = 0
    var ramPercentSum: Double = 0
    var ramPercentPeak: Double = 0
    var diskReadBytes: UInt64 = 0
    var diskWriteBytes: UInt64 = 0
    var thermalWarningCount: Int = 0
    var anomalyCount: Int = 0

    // Hourly breakdown (0...23)
    var hourlyBuckets: [Int: HourlyTrafficBucket] = [:]

    var totalNetworkBytes: UInt64 {
        downloadBytes &+ uploadBytes
    }

    /// Overall average download speed across monitored duration
    var avgDownloadSpeed: Double {
        monitoredSeconds > 0 ? Double(downloadBytes) / monitoredSeconds : 0
    }

    /// Overall average upload speed across monitored duration
    var avgUploadSpeed: Double {
        monitoredSeconds > 0 ? Double(uploadBytes) / monitoredSeconds : 0
    }

    /// Average download speed during active transfer intervals (> 1 KB/s)
    var avgActiveDownloadSpeed: Double {
        activeDownloadSamples > 0 ? activeDownloadSpeedSum / Double(activeDownloadSamples) : 0
    }

    /// Average upload speed during active transfer intervals (> 1 KB/s)
    var avgActiveUploadSpeed: Double {
        activeUploadSamples > 0 ? activeUploadSpeedSum / Double(activeUploadSamples) : 0
    }

    var avgCPUPercent: Double {
        sampleCount > 0 ? cpuSum / Double(sampleCount) : 0
    }

    var avgRAMPercent: Double {
        sampleCount > 0 ? ramPercentSum / Double(sampleCount) : 0
    }

    var parsedDate: Date? {
        DailyTelemetryRecord.dateKeyFormatter.date(from: dateKey)
    }

    var shortDisplayDate: String {
        guard let date = parsedDate else { return dateKey }
        return DailyTelemetryRecord.shortDisplayFormatter.string(from: date)
    }

    static let dateKeyFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()

    static let shortDisplayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d"
        return df
    }()

    static func todayKey(for date: Date = Date()) -> String {
        dateKeyFormatter.string(from: date)
    }
}

enum BehaviorCategory: String, Codable, CaseIterable {
    case cpuSpike = "CPU Spike"
    case memoryPressure = "Memory Pressure"
    case swapSurge = "Swap Surge"
    case thermalAlert = "Thermal Alert"
    case networkSpike = "Network Spike"
    case diskLow = "Low Disk Space"

    var icon: String {
        switch self {
        case .cpuSpike: return "cpu.fill"
        case .memoryPressure: return "memorychip.fill"
        case .swapSurge: return "arrow.left.arrow.right.square.fill"
        case .thermalAlert: return "flame.fill"
        case .networkSpike: return "bolt.horizontal.circle.fill"
        case .diskLow: return "internaldrive.fill"
        }
    }

    var color: Color {
        switch self {
        case .cpuSpike: return .orange
        case .memoryPressure: return .red
        case .swapSurge: return .purple
        case .thermalAlert: return .red
        case .networkSpike: return .blue
        case .diskLow: return .yellow
        }
    }
}

struct SystemBehaviorEvent: Codable, Identifiable {
    let id: UUID
    let timestamp: Date
    let category: BehaviorCategory
    let severity: LogSeverity
    let title: String
    let detail: String
    let metricValue: Double
    let topProcessName: String?
    let topProcessPID: Int32?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        category: BehaviorCategory,
        severity: LogSeverity,
        title: String,
        detail: String,
        metricValue: Double,
        topProcessName: String? = nil,
        topProcessPID: Int32? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.severity = severity
        self.title = title
        self.detail = detail
        self.metricValue = metricValue
        self.topProcessName = topProcessName
        self.topProcessPID = topProcessPID
    }
}

enum TelemetryFormatter {
    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(min(value, UInt64(Int64.max))), countStyle: .binary)
    }

    static func speed(_ bytesPerSec: Double) -> String {
        let clamped = max(0, bytesPerSec)
        if clamped < 1024 {
            return String(format: "%.0f B/s", clamped)
        } else if clamped < 1024 * 1024 {
            return String(format: "%.1f KB/s", clamped / 1024.0)
        } else if clamped < 1024 * 1024 * 1024 {
            return String(format: "%.2f MB/s", clamped / (1024.0 * 1024.0))
        } else {
            return String(format: "%.2f GB/s", clamped / (1024.0 * 1024.0 * 1024.0))
        }
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        if days > 0 {
            return "\(days)d \(hours)h \(mins)m"
        } else if hours > 0 {
            return "\(hours)h \(mins)m"
        } else {
            return "\(mins)m"
        }
    }
}
