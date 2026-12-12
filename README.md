# IPKillSwitch v2.7.0 for macOS

A native macOS SwiftUI **Zero-Leak Network Kill Switch**, **Outbound Threat / Trojan & Bot Monitor**, and **Persistence Auditor**.

## What's New in v2.7.0

1. **Zero-Leak Kill Switch & Instant Protection (`Kill Switch` tab)**
   - **Instant VPN Drop Detection (`NWPathMonitor`)**: Detects `utun*`, `ipsec*`, `ppp*`, and `wg*` drops in milliseconds instead of waiting for polling intervals.
   - **Passwordless Privileged Helper**: One-click installation of a strictly scoped `/usr/local/libexec/ipkillswitch-helper` so Auto-Protect, Global Panic Hotkey, and PF rules apply in `<50ms` without admin password prompts.
   - **Strict Always-On VPN Lock**: Locks macOS Packet Filter (`pf`) to allow outbound traffic exclusively through active VPN tunnel interfaces.
   - **DNS Leak Protection & Live DNS Leak Test**: Restricts port `53`/`853` to VPN interfaces and includes a built-in DNS resolver leak test.
   - **IPv6 Leak Protection**: Blocks outbound IPv6 leaks on non-VPN interfaces.
   - **Wi-Fi Network Profiles**: Auto-switches security posture (LAN access, Auto-Protect, Strict VPN, IPv6 block) when switching between Trusted (Home/Office) and Untrusted (Public) Wi-Fi SSIDs.
   - **Live Bandwidth Sparkline & Menu Bar Speed**: Real-time upload/download throughput graph and compact live speed readout in the macOS Menu Bar.
   - **Global Panic Hotkey (`⌘⇧K`)** & **Launch at Login (`SMAppService`)**.

2. **Enhanced Outbound Threat & Trojan/Bot Monitor (`Threat Monitor` tab)**
   - Live scanner of all active outbound TCP/UDP connections (`lsof` + `nettop` + `proc_pidpath` + `codesign`).
   - **GeoIP & ASN Enrichment**: Displays country flag, location, organization/ISP, and ASN for every remote IP.
   - **Binary SHA-256 Hashing & External Lookups**: Computes SHA-256 of executables with one-click **VirusTotal (IP & File Hash)** and **AbuseIPDB** lookups.
   - **Actionable macOS Notifications & Auto-Block**: Native `UserNotifications` with quick `Block IP` / `Kill Process` actions + optional automatic blocking of Critical threats.
   - **Persistence Correlation**: Flags active connections whose binaries are registered in `LaunchAgents` or `LaunchDaemons`.

3. **Persistence Auditor (`Persistence` tab)**
   - Scans `~/Library/LaunchAgents`, `/Library/LaunchAgents`, `/Library/LaunchDaemons`, and user `crontab`.
   - Highlights suspicious persistence entries (temp/hidden paths, Downloads executables, script downloaders, orphaned plists, `com.apple.*` impersonators) with one-click `Reveal Plist` and `launchctl unload -w`.

4. **Rules, Domains & Threat Intelligence Feeds (`Rules & Feeds` tab)**
   - **PF Tables (`table <ipkillswitch_blocklist>`)** supporting **IPv4, IPv6, CIDR ranges**, and **Blocked Domains** (auto-resolved to IPs).
   - **Auto-Updating Threat Intelligence Feeds**: Built-in support for **Feodo Tracker (abuse.ch)**, **Spamhaus DROP**, **Emerging Threats Compromised IPs**, and **CINS Army** with offline caching and optional automatic PF enforcement.
   - **JSON Rules Backup Import / Export** (IPs, CIDRs, Domains, Allowlist, Network Profiles).

5. **Security Logs (`Security Logs` tab)**
   - Real-time searchable, filterable security log with **TXT, CSV, and JSON** export.

## Build & Run

```bash
./build_app.sh
open IPKillSwitch.app
```

You can also open `Package.swift` directly in **Xcode**.

## Distribution Note (Developer ID + Notarization)

Because this app inspects system-wide processes (`lsof`, `nettop`, `codesign`) and manages macOS Packet Filter (`pfctl`), it operates outside the Mac App Store Sandbox and should be distributed directly using **Developer ID Application** signing + Apple **Notarization** (`notarytool`).
