import Foundation
import Network
import CoreWLAN

/// Real-time network path and Wi-Fi SSID monitor using `NWPathMonitor` and `CoreWLAN`.
/// Fires immediately (<50ms) when VPN interfaces go up/down or Wi-Fi networks change.
final class RealtimeNetworkService {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.ipkillswitch.nwpathmonitor", qos: .userInteractive)
    private var isStarted = false

    func start(onPathChange: @escaping @Sendable () -> Void) {
        guard !isStarted else { return }
        isStarted = true
        monitor.pathUpdateHandler = { _ in
            onPathChange()
        }
        monitor.start(queue: queue)
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        monitor.cancel()
    }

    /// Returns the current Wi-Fi SSID if connected to Wi-Fi, or nil if unavailable / Ethernet.
    static func currentWiFiSSID() -> String? {
        if let ssid = CWWiFiClient.shared().interface()?.ssid(), !ssid.isEmpty {
            return ssid
        }
        return nil
    }
}
