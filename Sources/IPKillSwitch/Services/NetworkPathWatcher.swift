import Foundation
import Network
import CoreWLAN
import Darwin

final class NetworkPathWatcher {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.ipkillswitch.pathwatcher", qos: .userInitiated)
    private var lastVPNNames: Set<String> = []
    private var lastSSID: String? = nil
    private var lastSampleTime: Date?
    private var lastTotalBytesIn: UInt64 = 0
    private var lastTotalBytesOut: UInt64 = 0

    var onNetworkPathChanged: ((_ vpnInterfaces: [VPNInterfaceInfo], _ ssid: String?, _ vpnDropped: Bool) -> Void)?

    func start() {
        lastVPNNames = Set(NetworkMonitorService.detectVPNInterfaces().map(\.name))
        lastSSID = Self.currentWiFiSSID()

        monitor.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            let currentVPNs = NetworkMonitorService.detectVPNInterfaces()
            let currentNames = Set(currentVPNs.map(\.name))
            let vpnDropped = !self.lastVPNNames.isEmpty && currentNames.isEmpty
            self.lastVPNNames = currentNames

            let ssid = Self.currentWiFiSSID()
            self.lastSSID = ssid

            DispatchQueue.main.async {
                self.onNetworkPathChanged?(currentVPNs, ssid, vpnDropped)
            }
        }
        monitor.start(queue: queue)
    }

    func stop() {
        monitor.cancel()
    }

    /// Reads current Wi-Fi SSID via CoreWLAN.
    static func currentWiFiSSID() -> String? {
        if let ssid = CWWiFiClient.shared().interface()?.ssid(), !ssid.isEmpty {
            return ssid
        }
        return nil
    }

    /// Samples system-wide upload/download bytes/sec using zero-cost `getifaddrs` (`AF_LINK`).
    func sampleBandwidthRate() -> BandwidthSample? {
        let (totalIn, totalOut) = Self.readTotalInterfaceBytes()
        let now = Date()
        defer {
            lastSampleTime = now
            lastTotalBytesIn = totalIn
            lastTotalBytesOut = totalOut
        }

        guard let prevTime = lastSampleTime else { return nil }
        let dt = now.timeIntervalSince(prevTime)
        guard dt > 0.1 else { return nil }

        let deltaIn = totalIn >= lastTotalBytesIn ? Double(totalIn - lastTotalBytesIn) : 0
        let deltaOut = totalOut >= lastTotalBytesOut ? Double(totalOut - lastTotalBytesOut) : 0

        return BandwidthSample(
            timestamp: now,
            uploadBytesPerSec: deltaOut / dt,
            downloadBytesPerSec: deltaIn / dt
        )
    }

    private static func readTotalInterfaceBytes() -> (bytesIn: UInt64, bytesOut: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr

        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            // Count physical interfaces (en*, bridge*) so VPN utun doesn't double-count traffic
            if isUp && !isLoopback && name.hasPrefix("en"),
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let dataPtr = current.pointee.ifa_data {
                let networkData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                totalIn += UInt64(networkData.ifi_ibytes)
                totalOut += UInt64(networkData.ifi_obytes)
            }
            ptr = current.pointee.ifa_next
        }
        return (totalIn, totalOut)
    }
}
