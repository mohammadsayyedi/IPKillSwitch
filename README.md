# IPKillSwitch v2.0 for macOS

A native macOS SwiftUI **Network Kill Switch**, **Real-Time VPN Guard**, and **Outbound EDR / Threat Monitor**.

## What's New in v2.0.0

1. **Pro Kill Switch & Real-Time VPN Guard (`Kill Switch` tab)**
   - **Sub-50ms VPN Drop Detection** via `NWPathMonitor` (no waiting for polling intervals).
   - **Two Kill Switch Modes**:
     - **Strict VPN-Only**: permits outbound traffic *only* through active VPN tunnel interfaces (`utun*`, `ipsec*`, `wg*`) while blocking non-VPN leaks.
     - **Full Block**: drops all outbound traffic except optional LAN and VPN server reconnection endpoint.
   - **IPv6 & Non-VPN DNS Leak Protection**: optional PF rules to drop all `inet6` traffic and block port `53`/`853` outside the tunnel.
   - **One-Click Passwordless Privileged Helper**: installs a scoped root helper so Auto-Protect and Kill Switch execute instantaneously without repeated admin password prompts.
   - **Built-in IPv4, IPv6 & DNS Leak Test**: checks live IPv6 reachability and `scutil --dns` resolvers.
   - **Automatic Wi-Fi Network Profiles**: distinguishes Trusted/Home Wi-Fi SSIDs from Public/Untrusted Wi-Fi and auto-enables Auto-Protect on untrusted networks.
   - **Live Throughput Chart (Swift Charts)**: real-time upload and download KB/s graph.
   - **Global Emergency Hotkey (`⌘⇧K`)**, **Launch at Login (`SMAppService`)**, and **Native macOS Notifications** with quick actions (**Block IP**, **Kill Process**, **Activate Kill Switch**).

2. **EDR-Grade Outbound Threat & Trojan/Bot Monitor (`Threat Monitor` tab)**
   - **Deep Process Forensics**:
     - Parent process (`PPID` + parent name) and full **Command-Line Arguments**.
     - Cached **SHA-256 Binary Hash** (CryptoKit) with one-click **VirusTotal** (File & IP) and **AbuseIPDB** lookup.
     - **Boot Persistence Detection**: flags untrusted binaries registered in `LaunchAgents` / `LaunchDaemons`.
   - **Real-Time Upload/Download Rates (KB/s)** and accurate **Reconnection-Cycle Beaconing** detection.
   - **GeoIP & ASN Context** for remote external endpoints.
   - **Per-App Firewall Policies & Interactive Alert Mode**: Allow or Block apps (with optional Auto-Kill on violation) and get prompted when a new untrusted app connects externally.

3. **Rules, CIDR Blocklist & Live Threat Intelligence (`Rules & Blocklist` tab)**
   - Block single **IPv4/IPv6** addresses or full **CIDR subnets** (e.g. `185.220.0.0/16`).
   - **Live Threat Intelligence Feed Sync**: one-click sync from **Abuse.ch Feodo Tracker**, **Emerging Threats Compromised IPs**, and **Spamhaus DROP**.
   - Manage Per-App Firewall Rules, Trusted Allowlist, and preview generated macOS `pf` rules.

4. **Security Logs (`Security Logs` tab) & Menu Bar Extra**
   - Real-time security event log with severity filters, search, and `.txt` export.
   - Native macOS Menu Bar dropdown with live transfer rates, Wi-Fi profile, Leak Test shortcut, and `⌘⇧K` Kill Switch toggle.

## Build & Run

```bash
./build_app.sh
open IPKillSwitch.app
```

You can also open `Package.swift` directly in **Xcode**.

## Distribution Note (Developer ID + Notarization)

Because this app inspects system-wide processes (`lsof`, `nettop`, `ps`, `codesign`) and manages macOS Packet Filter (`pfctl`), it operates outside the Mac App Store Sandbox and should be distributed directly using **Developer ID Application** signing + Apple **Notarization** (`notarytool`).
