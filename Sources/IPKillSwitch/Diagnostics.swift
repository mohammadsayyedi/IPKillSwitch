import Foundation
import IPKillSwitchCore

/// `IPKillSwitch --diagnose` prints what the app sees (snapshot, public IP consensus,
/// VPN server candidates, helper status, and the pf plan VPN Lock would apply) as
/// JSON and exits. Used for support and for verifying detection on a real machine.
enum Diagnostics {
    static func runIfRequested() {
        guard CommandLine.arguments.contains("--diagnose") else { return }

        let inspector = NetworkInspector()
        let firewall = FirewallController()
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var output = ""

        Task.detached {
            var snap = inspector.inspectLocal(into: NetworkSnapshot())
            let started = Date()
            let observation = await inspector.fetchPublicIPs(includeIPv6: snap.egressInterfaceV6 != nil)
            let elapsed = Date().timeIntervalSince(started)
            snap.publicIPv4 = observation.v4.displayValue
            snap.publicIPv6 = observation.v6.displayValue
            let candidates = inspector.endpointCandidates(physicalIP: snap.localIP)
            let status = firewall.status()

            var plan: [String: Any] = ["available": false]
            if let tunnel = snap.activeTunnel, !snap.vpnServerAddresses.isEmpty {
                let p = FirewallLockPlan(mode: .vpn, allowLAN: true, persist: true, tunnels: [tunnel], endpoints: snap.vpnServerAddresses)
                plan = ["available": true, "helperArguments": (try? p.helperArguments()) ?? []]
            }

            func describe(_ c: ConsensusResult) -> Any {
                switch c {
                case .unknown: return "unknown"
                case .agreed(let ip): return ["agreed": ip]
                case .single(let ip): return ["single": ip]
                case .conflicting(let ips): return ["conflicting": ips]
                }
            }

            let report: [String: Any] = [
                "snapshot": [
                    "localIP": snap.localIP ?? NSNull(),
                    "physicalInterface": snap.physicalInterface ?? NSNull(),
                    "routerIP": snap.routerIP ?? NSNull(),
                    "egressInterfaceV4": snap.egressInterfaceV4 ?? NSNull(),
                    "egressInterfaceV6": snap.egressInterfaceV6 ?? NSNull(),
                    "wifiDevice": snap.wifiDevice ?? NSNull(),
                    "wifiPowerOn": (snap.wifiPowerOn.map { NSNumber(value: $0) } as NSObject?) ?? NSNull(),
                    "wifiSSIDKnown": snap.wifiSSID != nil,
                    "vpnInterfaces": snap.vpnInterfaces,
                    "vpnServerAddresses": snap.vpnServerAddresses,
                    "vpnActive": snap.vpnActive,
                    "activeTunnel": snap.activeTunnel ?? NSNull(),
                    "ipv6LeakSuspected": snap.ipv6LeakSuspected
                ],
                "publicIP": [
                    "v4": describe(observation.v4),
                    "v6": describe(observation.v6),
                    "seconds": (elapsed * 100).rounded() / 100
                ],
                "endpointCandidates": candidates.map {
                    ["address": $0.address, "port": $0.port, "proto": $0.proto, "process": $0.processName, "looksLikeVPN": $0.looksLikeVPN]
                },
                "helper": [
                    "installed": firewall.isHelperInstalled,
                    "bundled": firewall.bundledHelperPath.map { $0 as Any } ?? NSNull(),
                    "status": status.map { ["version": $0.helperVersion ?? -1, "pfEnabled": $0.pfEnabled, "lockActive": $0.lockActive, "mode": $0.mode] as [String: Any] } ?? NSNull()
                ],
                "vpnLockPlan": plan
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                output = String(data: data, encoding: .utf8) ?? "{}"
            }
            done.signal()
        }
        done.wait()
        print(output)
        exit(0)
    }
}
