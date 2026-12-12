import Foundation
import Darwin
import IOKit
import IOKit.ps

actor SystemMonitorService {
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

        // 1. Network 64-bit interface counters
        let netTotals = readNetworkInterfaceTotals()
        var deltaRx: UInt64 = 0
        var deltaTx: UInt64 = 0
        if let prev = lastNetTotals, elapsed > 0 {
            // Guard against interface reset / counter drop
            deltaRx = netTotals.rx >= prev.rx ? (netTotals.rx - prev.rx) : 0
            deltaTx = netTotals.tx >= prev.tx ? (netTotals.tx - prev.tx) : 0
        }
        lastNetTotals = netTotals
        let dlSpeed = elapsed > 0 ? Double(deltaRx) / elapsed : 0
        let ulSpeed = elapsed > 0 ? Double(deltaTx) / elapsed : 0

        // 2. CPU usage
        let cpu = readCPUUsage()
        let loads = readLoadAverages()

        // 3. Memory & Swap
        let mem = readMemoryUsage()
        let swap = readSwapUsage()

        // 4. Disk Space & I/O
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

        // 5. Thermal & Power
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

    // MARK: - Top Processes

    func fetchTopProcesses(limit: Int = 8) async -> (topCPU: [ProcessResourceInfo], topMemory: [ProcessResourceInfo]) {
        let result = await ShellRunner.run("/bin/ps", arguments: ["-Aceo", "pid,pcpu,pmem,rss,comm"], timeout: 3.0)
        guard result.exitCode == 0 else { return ([], []) }

        var processes: [ProcessResourceInfo] = []
        let lines = result.stdout.split(separator: "\n", omittingEmptySubsequences: true)
        for line in lines.dropFirst() {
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
    }

    // MARK: - 64-bit Network Interface Counters (NET_RT_IFLIST2)

    private func readNetworkInterfaceTotals() -> (rx: UInt64, tx: UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len: size_t = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0, len > 0 else {
            return readNetworkTotalsFallback()
        }

        var buffer = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &len, nil, 0) == 0 else {
            return readNetworkTotalsFallback()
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

        if foundPhysical {
            return (physicalRx, physicalTx)
        }
        return (fallbackRx, fallbackTx)
    }

    private func readNetworkTotalsFallback() -> (rx: UInt64, tx: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let dataPtr = current.pointee.ifa_data {
                let name = String(cString: current.pointee.ifa_name)
                if name.hasPrefix("en") || name.hasPrefix("pdp_ip") {
                    let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                    rx &+= UInt64(data.ifi_ibytes)
                    tx &+= UInt64(data.ifi_obytes)
                }
            }
            ptr = current.pointee.ifa_next
        }
        return (rx, tx)
    }

    // MARK: - CPU Usage & Load Averages

    private func readCPUUsage() -> (total: Double, user: Double, system: Double, idle: Double) {
        var cpuInfo = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &cpuInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return (0, 0, 0, 100)
        }

        let user = UInt64(cpuInfo.cpu_ticks.0)
        let system = UInt64(cpuInfo.cpu_ticks.1)
        let idle = UInt64(cpuInfo.cpu_ticks.2)
        let nice = UInt64(cpuInfo.cpu_ticks.3)

        defer { lastCPUTicks = (user, system, idle, nice) }

        guard let prev = lastCPUTicks else {
            return (0, 0, 0, 100)
        }

        let dUser = user >= prev.user ? (user - prev.user) : 0
        let dSys = system >= prev.system ? (system - prev.system) : 0
        let dIdle = idle >= prev.idle ? (idle - prev.idle) : 0
        let dNice = nice >= prev.nice ? (nice - prev.nice) : 0
        let totalTicks = Double(dUser + dSys + dIdle + dNice)
        guard totalTicks > 0 else { return (0, 0, 0, 100) }

        let userPct = (Double(dUser + dNice) / totalTicks) * 100.0
        let sysPct = (Double(dSys) / totalTicks) * 100.0
        let idlePct = (Double(dIdle) / totalTicks) * 100.0
        let usedPct = min(100.0, max(0.0, userPct + sysPct))
        return (usedPct, userPct, sysPct, idlePct)
    }

    private func readLoadAverages() -> (Double, Double, Double) {
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 {
            return (loads[0], loads[1], loads[2])
        }
        return (0, 0, 0)
    }

    // MARK: - Memory & Swap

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

        let pressure: MemoryPressureLevel
        if usedPct >= 88.0 {
            pressure = .critical
        } else if usedPct >= 75.0 {
            pressure = .warning
        } else {
            pressure = .normal
        }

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

    // MARK: - Disk Space & I/O

    private func readDiskSpace() -> (total: UInt64, used: UInt64, free: UInt64, usedPercent: Double) {
        let url = URL(fileURLWithPath: "/")
        guard let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]),
        let total = values.volumeTotalCapacity, total > 0 else {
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
        let pct = (Double(usedU64) / Double(totalU64)) * 100.0
        return (totalU64, usedU64, freeU64, pct)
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
                if let r = prop["Bytes (Read)"] as? NSNumber {
                    totalRead &+= r.uint64Value
                }
                if let w = prop["Bytes (Write)"] as? NSNumber {
                    totalWrite &+= w.uint64Value
                }
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return (totalRead, totalWrite)
    }

    // MARK: - Thermal & Battery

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
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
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
