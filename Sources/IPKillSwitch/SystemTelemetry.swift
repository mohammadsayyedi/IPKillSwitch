import Foundation
import SwiftUI
import Darwin
import IOKit
import IOKit.ps
import AppKit

enum MemoryPressureLevel: String, Codable {
    case normal = "Normal"
    case warning = "Warning"
    case critical = "Critical"

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.normal, .persian): return "عادی"
        case (.normal, .english): return "Normal"
        case (.warning, .persian): return "هشدار"
        case (.warning, .english): return "Warning"
        case (.critical, .persian): return "بحرانی"
        case (.critical, .english): return "Critical"
        }
    }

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

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.nominal, .persian): return "نرمال"
        case (.nominal, .english): return "Nominal"
        case (.fair, .persian): return "متوسط"
        case (.fair, .english): return "Fair"
        case (.serious, .persian): return "داغ"
        case (.serious, .english): return "Serious"
        case (.critical, .persian): return "بحرانی"
        case (.critical, .english): return "Critical"
        }
    }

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

    // Network (64-bit interface counters)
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

    // Memory & Swap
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

    // Disk Space & I/O
    let diskTotalBytes: UInt64
    let diskUsedBytes: UInt64
    let diskFreeBytes: UInt64
    let diskUsedPercent: Double
    let diskReadBytesPerSec: Double
    let diskWriteBytesPerSec: Double

    // Thermal & Power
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
}

struct DailyTelemetryRecord: Codable, Identifiable {
    var id: String { dateKey }
    let dateKey: String // "YYYY-MM-DD"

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

    var hourlyBuckets: [Int: HourlyTrafficBucket] = [:]

    var totalNetworkBytes: UInt64 { downloadBytes &+ uploadBytes }
    var avgDownloadSpeed: Double { monitoredSeconds > 0 ? Double(downloadBytes) / monitoredSeconds : 0 }
    var avgUploadSpeed: Double { monitoredSeconds > 0 ? Double(uploadBytes) / monitoredSeconds : 0 }
    var avgActiveDownloadSpeed: Double { activeDownloadSamples > 0 ? activeDownloadSpeedSum / Double(activeDownloadSamples) : 0 }
    var avgActiveUploadSpeed: Double { activeUploadSamples > 0 ? activeUploadSpeedSum / Double(activeUploadSamples) : 0 }
    var avgCPUPercent: Double { sampleCount > 0 ? cpuSum / Double(sampleCount) : 0 }
    var avgRAMPercent: Double { sampleCount > 0 ? ramPercentSum / Double(sampleCount) : 0 }

    var shortDisplayDate: String {
        guard let date = DailyTelemetryRecord.dateKeyFormatter.date(from: dateKey) else { return dateKey }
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
    case cpuSpike
    case memoryPressure
    case swapSurge
    case thermalAlert
    case networkSpike
    case diskLow

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.cpuSpike, .persian): return "جهش CPU"
        case (.cpuSpike, .english): return "CPU Spike"
        case (.memoryPressure, .persian): return "فشار RAM"
        case (.memoryPressure, .english): return "Memory Pressure"
        case (.swapSurge, .persian): return "جهش Swap"
        case (.swapSurge, .english): return "Swap Surge"
        case (.thermalAlert, .persian): return "هشدار حرارتی"
        case (.thermalAlert, .english): return "Thermal Alert"
        case (.networkSpike, .persian): return "جهش شبکه"
        case (.networkSpike, .english): return "Network Spike"
        case (.diskLow, .persian): return "کمبود فضای دیسک"
        case (.diskLow, .english): return "Low Disk Space"
        }
    }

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
    let isCritical: Bool
    let title: String
    let detail: String
    let metricValue: Double
    let topProcessName: String?
    let topProcessPID: Int32?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        category: BehaviorCategory,
        isCritical: Bool,
        title: String,
        detail: String,
        metricValue: Double,
        topProcessName: String? = nil,
        topProcessPID: Int32? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.isCritical = isCritical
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

// MARK: - Native macOS Hardware & Interface Sampler

actor SystemHardwareMonitor {
    struct SampleResult {
        let snapshot: SystemMetricsSnapshot
        let deltaRxBytes: UInt64
        let deltaTxBytes: UInt64
        let deltaDiskReadBytes: UInt64
        let deltaDiskWriteBytes: UInt64
        let elapsedSeconds: Double
    }

    private var lastSampleDate: Date?
    private var lastCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var lastNetTotals: (rx: UInt64, tx: UInt64)?
    private var lastDiskTotals: (read: UInt64, write: UInt64)?

    func sampleMetrics() -> SampleResult {
        let now = Date()
        let elapsed = lastSampleDate.map { max(0.25, now.timeIntervalSince($0)) } ?? 0
        lastSampleDate = now

        let netTotals = readNetworkInterfaceTotals()
        var deltaRx: UInt64 = 0
        var deltaTx: UInt64 = 0
        if let prev = lastNetTotals, elapsed > 0 {
            deltaRx = netTotals.rx >= prev.rx ? (netTotals.rx - prev.rx) : 0
            deltaTx = netTotals.tx >= prev.tx ? (netTotals.tx - prev.tx) : 0
        }
        lastNetTotals = netTotals
        let dlSpeed = elapsed > 0 ? Double(deltaRx) / elapsed : 0
        let ulSpeed = elapsed > 0 ? Double(deltaTx) / elapsed : 0

        let cpu = readCPUUsage()
        let loads = readLoadAverages()
        let mem = readMemoryUsage()
        let swap = readSwapUsage()
        let diskSpace = readDiskSpace()
        let diskTotals = readDiskIOTotals()

        var deltaDiskRead: UInt64 = 0
        var deltaDiskWrite: UInt64 = 0
        if let prevDisk = lastDiskTotals, elapsed > 0 {
            deltaDiskRead = diskTotals.read >= prevDisk.read ? (diskTotals.read - prevDisk.read) : 0
            deltaDiskWrite = diskTotals.write >= prevDisk.write ? (diskTotals.write - prevDisk.write) : 0
        }
        lastDiskTotals = diskTotals
        let diskReadSpeed = elapsed > 0 ? Double(deltaDiskRead) / elapsed : 0
        let diskWriteSpeed = elapsed > 0 ? Double(deltaDiskWrite) / elapsed : 0

        let thermal = readThermalLevel()
        let power = readPowerInfo()

        let snapshot = SystemMetricsSnapshot(
            timestamp: now,
            downloadBytesPerSec: dlSpeed,
            uploadBytesPerSec: ulSpeed,
            totalInterfaceRxBytes: netTotals.rx,
            totalInterfaceTxBytes: netTotals.tx,
            cpuTotalPercent: cpu.total,
            cpuUserPercent: cpu.user,
            cpuSystemPercent: cpu.system,
            cpuIdlePercent: cpu.idle,
            cpuCoreCount: ProcessInfo.processInfo.activeProcessorCount,
            loadAvg1m: loads.0,
            loadAvg5m: loads.1,
            loadAvg15m: loads.2,
            ramTotalBytes: mem.total,
            ramUsedBytes: mem.used,
            ramAppBytes: mem.app,
            ramWiredBytes: mem.wired,
            ramCompressedBytes: mem.compressed,
            ramFreeBytes: mem.free,
            ramUsedPercent: mem.usedPercent,
            swapUsedBytes: swap.used,
            swapTotalBytes: swap.total,
            memoryPressure: mem.pressure,
            diskTotalBytes: diskSpace.total,
            diskUsedBytes: diskSpace.used,
            diskFreeBytes: diskSpace.free,
            diskUsedPercent: diskSpace.usedPercent,
            diskReadBytesPerSec: diskReadSpeed,
            diskWriteBytesPerSec: diskWriteSpeed,
            thermalState: thermal,
            batteryPercent: power.batteryPercent,
            isCharging: power.isCharging,
            powerSource: power.powerSource,
            uptimeSeconds: ProcessInfo.processInfo.systemUptime
        )

        return SampleResult(
            snapshot: snapshot,
            deltaRxBytes: deltaRx,
            deltaTxBytes: deltaTx,
            deltaDiskReadBytes: deltaDiskRead,
            deltaDiskWriteBytes: deltaDiskWrite,
            elapsedSeconds: elapsed
        )
    }

    func fetchTopProcesses(limit: Int = 8) -> (topCPU: [ProcessResourceInfo], topMemory: [ProcessResourceInfo]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Aceo", "pid,pcpu,pmem,rss,comm"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let output = String(data: data, encoding: .utf8) else {
                return ([], [])
            }

            var processes: [ProcessResourceInfo] = []
            for line in output.split(separator: "\n", omittingEmptySubsequences: true).dropFirst() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let parts = trimmed.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
                guard parts.count >= 5,
                      let pid = Int32(parts[0]),
                      let cpu = Double(parts[1]),
                      let mem = Double(parts[2]),
                      let rssKB = UInt64(parts[3]) else {
                    continue
                }
                let rawName = String(parts[4]).trimmingCharacters(in: .whitespaces)
                let displayName = (rawName as NSString).lastPathComponent
                processes.append(ProcessResourceInfo(
                    id: pid,
                    pid: pid,
                    name: displayName.isEmpty ? rawName : displayName,
                    cpuPercent: cpu,
                    memoryPercent: mem,
                    residentBytes: rssKB * 1024
                ))
            }

            let topCPU = Array(processes.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(limit))
            let topMem = Array(processes.sorted { $0.residentBytes > $1.residentBytes }.prefix(limit))
            return (topCPU, topMem)
        } catch {
            return ([], [])
        }
    }

    private func readNetworkInterfaceTotals() -> (rx: UInt64, tx: UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len: size_t = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0, len > 0 else {
            return (0, 0)
        }

        var buffer = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &len, nil, 0) == 0 else {
            return (0, 0)
        }

        var physicalRx: UInt64 = 0
        var physicalTx: UInt64 = 0
        var fallbackRx: UInt64 = 0
        var fallbackTx: UInt64 = 0
        var foundPhysical = false

        buffer.withUnsafeBytes { rawBuf in
            guard let basePtr = rawBuf.baseAddress else { return }
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= len {
                let msgPtr = basePtr.advanced(by: offset)
                let hdr = msgPtr.assumingMemoryBound(to: if_msghdr.self).pointee
                let msgLen = Int(hdr.ifm_msglen)
                guard msgLen > 0, offset + msgLen <= len else { break }

                if Int32(hdr.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= len {
                    let hdr2 = msgPtr.assumingMemoryBound(to: if_msghdr2.self).pointee
                    let flags = hdr2.ifm_flags
                    let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
                    let isLoopback = (flags & IFF_LOOPBACK) != 0

                    if isUp && !isLoopback {
                        var nameBuf = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                        if if_indextoname(UInt32(hdr2.ifm_index), &nameBuf) != nil {
                            let name = String(cString: nameBuf)
                            let rx = hdr2.ifm_data.ifi_ibytes
                            let tx = hdr2.ifm_data.ifi_obytes

                            if name.hasPrefix("en") || name.hasPrefix("pdp_ip") || name.hasPrefix("bridge") {
                                physicalRx &+= rx
                                physicalTx &+= tx
                                foundPhysical = true
                            } else if !name.hasPrefix("awdl") && !name.hasPrefix("llw") && !name.hasPrefix("anpi") && !name.hasPrefix("ap") && !name.hasPrefix("gif") && !name.hasPrefix("stf") {
                                fallbackRx &+= rx
                                fallbackTx &+= tx
                            }
                        }
                    }
                }
                offset += msgLen
            }
        }

        return foundPhysical ? (physicalRx, physicalTx) : (fallbackRx, fallbackTx)
    }

    private func readCPUUsage() -> (total: Double, user: Double, system: Double, idle: Double) {
        var cpuInfo = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &cpuInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0, 0, 100) }

        let user = UInt64(cpuInfo.cpu_ticks.0)
        let system = UInt64(cpuInfo.cpu_ticks.1)
        let idle = UInt64(cpuInfo.cpu_ticks.2)
        let nice = UInt64(cpuInfo.cpu_ticks.3)
        defer { lastCPUTicks = (user, system, idle, nice) }

        guard let prev = lastCPUTicks else { return (0, 0, 0, 100) }
        let dUser = user >= prev.user ? (user - prev.user) : 0
        let dSys = system >= prev.system ? (system - prev.system) : 0
        let dIdle = idle >= prev.idle ? (idle - prev.idle) : 0
        let dNice = nice >= prev.nice ? (nice - prev.nice) : 0
        let totalTicks = Double(dUser + dSys + dIdle + dNice)
        guard totalTicks > 0 else { return (0, 0, 0, 100) }

        let userPct = (Double(dUser + dNice) / totalTicks) * 100.0
        let sysPct = (Double(dSys) / totalTicks) * 100.0
        let idlePct = (Double(dIdle) / totalTicks) * 100.0
        return (min(100.0, max(0.0, userPct + sysPct)), userPct, sysPct, idlePct)
    }

    private func readLoadAverages() -> (Double, Double, Double) {
        var loads = [Double](repeating: 0, count: 3)
        return getloadavg(&loads, 3) == 3 ? (loads[0], loads[1], loads[2]) : (0, 0, 0)
    }

    private func readMemoryUsage() -> (total: UInt64, used: UInt64, app: UInt64, wired: UInt64, compressed: UInt64, free: UInt64, usedPercent: Double, pressure: MemoryPressureLevel) {
        let totalRAM = ProcessInfo.processInfo.physicalMemory
        var pageSize: vm_size_t = 4096
        host_page_size(mach_host_self(), &pageSize)
        let ps = UInt64(pageSize)

        var vmStats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS, totalRAM > 0 else {
            return (totalRAM, 0, 0, 0, 0, totalRAM, 0, .normal)
        }

        let internalPages = UInt64(vmStats.internal_page_count)
        let purgeablePages = UInt64(vmStats.purgeable_count)
        let appBytes = (internalPages > purgeablePages ? (internalPages - purgeablePages) : 0) * ps
        let wiredBytes = UInt64(vmStats.wire_count) * ps
        let compressedBytes = UInt64(vmStats.compressor_page_count) * ps

        let usedBytes = min(totalRAM, appBytes + wiredBytes + compressedBytes)
        let freeBytes = totalRAM > usedBytes ? (totalRAM - usedBytes) : 0
        let usedPct = (Double(usedBytes) / Double(totalRAM)) * 100.0

        let pressure: MemoryPressureLevel = usedPct >= 88.0 ? .critical : (usedPct >= 75.0 ? .warning : .normal)
        return (totalRAM, usedBytes, appBytes, wiredBytes, compressedBytes, freeBytes, usedPct, pressure)
    }

    private func readSwapUsage() -> (used: UInt64, total: UInt64) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            return (swap.xsu_used, swap.xsu_total)
        }
        return (0, 0)
    }

    private func readDiskSpace() -> (total: UInt64, used: UInt64, free: UInt64, usedPercent: Double) {
        let url = URL(fileURLWithPath: "/")
        guard let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]), let total = values.volumeTotalCapacity, total > 0 else {
            return (0, 0, 0, 0)
        }
        let totalU64 = UInt64(total)
        let freeU64: UInt64
        if let importantFree = values.volumeAvailableCapacityForImportantUsage, importantFree >= 0 {
            freeU64 = UInt64(importantFree)
        } else if let avail = values.volumeAvailableCapacity, avail >= 0 {
            freeU64 = UInt64(avail)
        } else {
            freeU64 = 0
        }
        let usedU64 = totalU64 > freeU64 ? (totalU64 - freeU64) : 0
        return (totalU64, usedU64, freeU64, (Double(usedU64) / Double(totalU64)) * 100.0)
    }

    private func readDiskIOTotals() -> (read: UInt64, write: UInt64) {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOBlockStorageDriver")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return (0, 0)
        }
        defer { IOObjectRelease(iterator) }

        var totalRead: UInt64 = 0
        var totalWrite: UInt64 = 0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let prop = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                if let r = prop["Bytes (Read)"] as? NSNumber { totalRead &+= r.uint64Value }
                if let w = prop["Bytes (Write)"] as? NSNumber { totalWrite &+= w.uint64Value }
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return (totalRead, totalWrite)
    }

    private func readThermalLevel() -> ThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }

    private func readPowerInfo() -> (batteryPercent: Int?, isCharging: Bool, powerSource: String) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            return (nil, false, "AC Power")
        }
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
            let type = desc[kIOPSTypeKey] as? String ?? ""
            if type == kIOPSInternalBatteryType {
                let currentCap = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
                let maxCap = desc[kIOPSMaxCapacityKey] as? Int ?? 100
                let pct = maxCap > 0 ? Int((Double(currentCap) / Double(maxCap)) * 100.0) : currentCap
                let isCharging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
                let state = desc[kIOPSPowerSourceStateKey] as? String ?? kIOPSACPowerValue
                let source = (state == kIOPSBatteryPowerValue) ? "Battery" : "AC Power"
                return (pct, isCharging, source)
            }
        }
        return (nil, false, "AC Power")
    }
}

// MARK: - Persistent Daily Store & Behavior Controller

private struct PersistedTelemetryPayload: Codable {
    var dailyRecords: [String: DailyTelemetryRecord]
    var behaviorEvents: [SystemBehaviorEvent]
}

@MainActor
final class SystemTelemetryController: ObservableObject {
    @Published var latestMetrics: SystemMetricsSnapshot = .empty
    @Published var metricsHistory: [SystemMetricsSnapshot] = []
    @Published var topCPUProcesses: [ProcessResourceInfo] = []
    @Published var topMemoryProcesses: [ProcessResourceInfo] = []
    @Published var dailyTelemetry: [DailyTelemetryRecord] = []
    @Published var todayTelemetry: DailyTelemetryRecord = DailyTelemetryRecord(dateKey: DailyTelemetryRecord.todayKey())
    @Published var behaviorEvents: [SystemBehaviorEvent] = []

    let storageURL: URL

    private let hardwareMonitor = SystemHardwareMonitor()
    private var dailyRecords: [String: DailyTelemetryRecord] = [:]
    private var samplingTask: Task<Void, Never>?
    private var tickCount: Int = 0
    private var isForeground: Bool = false
    private var consecutiveHighCPU: Int = 0
    private var consecutiveHighRAM: Int = 0
    private var consecutiveNetSpike: Int = 0
    private var lastSwapBytes: UInt64 = 0
    private var lastEventTime: [BehaviorCategory: Date] = [:]
    private var lastSaveDate: Date = .distantPast
    private var terminationObserver: NSObjectProtocol?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("IPKillSwitch", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageURL = dir.appendingPathComponent("telemetry_history.json")

        loadFromDisk()
        ensureTodayRecordExists()
        syncPublished()

        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.saveToDisk()
            }
        }

        startSampling()
    }

    deinit {
        samplingTask?.cancel()
        if let obs = terminationObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    func setForeground(_ active: Bool) {
        guard isForeground != active else { return }
        isForeground = active
        if active {
            Task { @MainActor [weak self] in
                await self?.collectSample()
            }
        }
    }

    private func startSampling() {
        samplingTask?.cancel()
        samplingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                await self.collectSample()
                let sleepSec: UInt64 = self.isForeground ? 2 : 15
                try? await Task.sleep(nanoseconds: sleepSec * 1_000_000_000)
            }
        }
    }

    private func collectSample() async {
        let sample = await hardwareMonitor.sampleMetrics()
        latestMetrics = sample.snapshot
        metricsHistory.append(sample.snapshot)
        if metricsHistory.count > 90 {
            metricsHistory.removeFirst(metricsHistory.count - 90)
        }

        tickCount += 1
        if isForeground && (tickCount == 1 || tickCount % 2 == 0) {
            let (cpu, mem) = await hardwareMonitor.fetchTopProcesses(limit: 8)
            topCPUProcesses = cpu
            topMemoryProcesses = mem
        }

        recordSample(sample)
    }

    private func recordSample(_ sample: SystemHardwareMonitor.SampleResult) {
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

        let newEvents = evaluateAnomalies(snapshot: snap)
        if !newEvents.isEmpty {
            rec.anomalyCount += newEvents.count
            for ev in newEvents {
                behaviorEvents.insert(ev, at: 0)
            }
            if behaviorEvents.count > 250 {
                behaviorEvents.removeLast(behaviorEvents.count - 250)
            }
        }

        dailyRecords[key] = rec
        pruneOldDays()
        syncPublished()

        if Date().timeIntervalSince(lastSaveDate) >= 15.0 || !newEvents.isEmpty {
            saveToDisk()
        }
    }

    private func evaluateAnomalies(snapshot: SystemMetricsSnapshot) -> [SystemBehaviorEvent] {
        var events: [SystemBehaviorEvent] = []
        let now = snapshot.timestamp
        let topCPU = topCPUProcesses.first
        let topMem = topMemoryProcesses.first

        func canEmit(_ category: BehaviorCategory, cooldown: TimeInterval) -> Bool {
            if let last = lastEventTime[category], now.timeIntervalSince(last) < cooldown {
                return false
            }
            lastEventTime[category] = now
            return true
        }

        if snapshot.cpuTotalPercent >= 85.0 {
            consecutiveHighCPU += 1
            if consecutiveHighCPU >= 3 && canEmit(.cpuSpike, cooldown: 120) {
                let proc = topCPU.map { "Top: \($0.name) (PID \($0.pid), \(String(format: "%.1f%%", $0.cpuPercent)))" } ?? "Sustained high CPU"
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .cpuSpike,
                    isCritical: snapshot.cpuTotalPercent >= 95.0,
                    title: String(format: "High CPU Usage (%.1f%%)", snapshot.cpuTotalPercent),
                    detail: "\(proc) | Load: \(String(format: "%.2f", snapshot.loadAvg1m))",
                    metricValue: snapshot.cpuTotalPercent,
                    topProcessName: topCPU?.name,
                    topProcessPID: topCPU?.pid
                ))
            }
        } else {
            consecutiveHighCPU = 0
        }

        if snapshot.ramUsedPercent >= 88.0 || snapshot.memoryPressure == .critical {
            consecutiveHighRAM += 1
            if consecutiveHighRAM >= 3 && canEmit(.memoryPressure, cooldown: 180) {
                let proc = topMem.map { "Top: \($0.name) (\(TelemetryFormatter.bytes($0.residentBytes)))" } ?? "High RAM utilization"
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .memoryPressure,
                    isCritical: true,
                    title: String(format: "High Memory Pressure (%.1f%%)", snapshot.ramUsedPercent),
                    detail: "\(TelemetryFormatter.bytes(snapshot.ramUsedBytes)) / \(TelemetryFormatter.bytes(snapshot.ramTotalBytes)) | \(proc)",
                    metricValue: snapshot.ramUsedPercent,
                    topProcessName: topMem?.name,
                    topProcessPID: topMem?.pid
                ))
            }
        } else {
            consecutiveHighRAM = 0
        }

        if snapshot.swapUsedBytes >= 2 * 1024 * 1024 * 1024 && lastSwapBytes > 0 && snapshot.swapUsedBytes > lastSwapBytes + (256 * 1024 * 1024) {
            if canEmit(.swapSurge, cooldown: 300) {
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .swapSurge,
                    isCritical: false,
                    title: "Swap Surge (\(TelemetryFormatter.bytes(snapshot.swapUsedBytes)))",
                    detail: "macOS rapidly expanded swap memory.",
                    metricValue: Double(snapshot.swapUsedBytes),
                    topProcessName: topMem?.name,
                    topProcessPID: topMem?.pid
                ))
            }
        }
        lastSwapBytes = snapshot.swapUsedBytes

        if snapshot.thermalState == .serious || snapshot.thermalState == .critical {
            if canEmit(.thermalAlert, cooldown: 180) {
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .thermalAlert,
                    isCritical: snapshot.thermalState == .critical,
                    title: "Thermal State: \(snapshot.thermalState.rawValue)",
                    detail: String(format: "Elevated system thermals (CPU %.1f%%).", snapshot.cpuTotalPercent),
                    metricValue: snapshot.cpuTotalPercent,
                    topProcessName: topCPU?.name,
                    topProcessPID: topCPU?.pid
                ))
            }
        }

        if snapshot.downloadBytesPerSec >= 20 * 1024 * 1024 || snapshot.uploadBytesPerSec >= 8 * 1024 * 1024 {
            consecutiveNetSpike += 1
            if consecutiveNetSpike >= 3 && canEmit(.networkSpike, cooldown: 180) {
                let isUpload = snapshot.uploadBytesPerSec >= 8 * 1024 * 1024
                let rate = isUpload ? snapshot.uploadBytesPerSec : snapshot.downloadBytesPerSec
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .networkSpike,
                    isCritical: false,
                    title: "\(isUpload ? "Upload" : "Download") Spike (\(TelemetryFormatter.speed(rate)))",
                    detail: "DL: \(TelemetryFormatter.speed(snapshot.downloadBytesPerSec)) • UL: \(TelemetryFormatter.speed(snapshot.uploadBytesPerSec))",
                    metricValue: rate
                ))
            }
        } else {
            consecutiveNetSpike = 0
        }

        if snapshot.diskTotalBytes > 0 && snapshot.diskUsedPercent >= 90.0 {
            if canEmit(.diskLow, cooldown: 1800) {
                events.append(SystemBehaviorEvent(
                    timestamp: now,
                    category: .diskLow,
                    isCritical: snapshot.diskUsedPercent >= 95.0,
                    title: String(format: "Low Disk Space (%.1f%% Used)", snapshot.diskUsedPercent),
                    detail: "\(TelemetryFormatter.bytes(snapshot.diskFreeBytes)) free remaining.",
                    metricValue: snapshot.diskUsedPercent
                ))
            }
        }

        return events
    }

    func resetToday() {
        let key = DailyTelemetryRecord.todayKey()
        dailyRecords[key] = DailyTelemetryRecord(dateKey: key)
        syncPublished()
        saveToDisk()
    }

    func clearBehaviorEvents() {
        behaviorEvents.removeAll()
        saveToDisk()
    }

    func revealStorageInFinder() {
        saveToDisk()
        NSWorkspace.shared.activateFileViewerSelecting([storageURL])
    }

    func exportDailyCSV() -> String {
        var lines = [
            "Date,Download (Bytes),Download,Upload (Bytes),Upload,Total,Avg DL Speed (B/s),Avg UL Speed (B/s),Peak DL Speed (B/s),Peak UL Speed (B/s),Avg CPU (%),Peak CPU (%),Avg RAM (%),Peak RAM (%),Disk Read (Bytes),Disk Write (Bytes),Anomalies,Monitored Seconds"
        ]
        for rec in dailyTelemetry {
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
                "\(rec.diskReadBytes)",
                "\(rec.diskWriteBytes)",
                "\(rec.anomalyCount)",
                String(format: "%.0f", rec.monitoredSeconds)
            ].joined(separator: ",")
            lines.append(row)
        }
        return lines.joined(separator: "\n")
    }

    func saveToDisk() {
        let payload = PersistedTelemetryPayload(dailyRecords: dailyRecords, behaviorEvents: behaviorEvents)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(payload) {
            try? data.write(to: storageURL, options: [.atomic])
            lastSaveDate = Date()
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

    private func pruneOldDays() {
        if dailyRecords.count > 90 {
            let sortedKeys = dailyRecords.keys.sorted()
            for k in sortedKeys.prefix(dailyRecords.count - 90) {
                dailyRecords.removeValue(forKey: k)
            }
        }
    }

    private func syncPublished() {
        let key = DailyTelemetryRecord.todayKey()
        todayTelemetry = dailyRecords[key] ?? DailyTelemetryRecord(dateKey: key)
        dailyTelemetry = dailyRecords.values.sorted { $0.dateKey > $1.dateKey }
    }
}
