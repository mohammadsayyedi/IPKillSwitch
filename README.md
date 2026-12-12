# IPKillSwitch for macOS

A native macOS SwiftUI **Network Kill Switch** and **Outbound Threat / Trojan & Bot Monitor**.

## Features

1. **Kill Switch & Network Guard (`Kill Switch` tab)**
   - Live Public IP, Geolocation, and ISP monitoring.
   - Automatic VPN interface detection (`utun*`, `ipsec*`, `ppp*`, `wg*`).
   - One-click **Activate Kill Switch** / **Restore Network** powered by macOS Packet Filter (`pfctl`) using an isolated anchor (`com.ipkillswitch`).
   - **Auto-Protect**: automatically triggers the Kill Switch when your VPN drops or your public IP changes unexpectedly.
   - Optional **Allow LAN** and **Allowed VPN Server IP** exceptions + **Emergency Flush PF** button.

2. **Outbound Threat & Trojan/Bot Monitor (`Threat Monitor` tab)**
   - Live scanner of all active outbound TCP/UDP connections (`lsof` + `nettop` + `proc_pidpath` + `codesign`).
   - Shows per-connection **Process Name**, **PID**, **Executable Path**, **Code Signature Status**, **Remote IP / Reverse DNS**, **Port**, and **Outbound / Inbound Data Volume**.
   - **Heuristic Threat Scoring Engine (0–100)** that flags:
     - Unsigned or invalidly signed binaries sending outbound data
     - Processes executed from suspicious paths (`/tmp`, `/var/tmp`, hidden dot-folders, `Downloads`)
     - Known malware/RAT/C2/botnet ports (`4444`, `1337`, `31337`, `6667`, `5555`, `9001`, etc.)
     - Living-off-the-land CLI tools (`curl`, `nc`, `python`, `bash`, etc.) connecting externally
     - High outbound upload volume / potential data exfiltration ratios
     - Bot-like periodic beaconing patterns
     - Custom Threat Intelligence Watchlist / Blocklisted IPs
   - **One-click Response Actions**: Block Remote IP (via `pfctl`), Kill Process, Reveal Binary in Finder, or Mark as Trusted.

3. **Bandwidth & Daily Usage Tracker (`Bandwidth & Daily` tab)**
   - Live system-wide **Download** and **Upload** throughput via 64-bit macOS `NET_RT_IFLIST2` interface counters.
   - Persistent daily history stored in `~/Library/Application Support/IPKillSwitch/telemetry_history.json` (up to 90 days): daily Download, Upload, Total, Overall & Active Average Speed, Peak Speed, and 24-hour breakdown.
   - Interactive live throughput, hourly, and multi-day comparison charts (`7 / 14 / 30 Days / All`) with **CSV Export**.

4. **System Infrastructure & Behavior Monitor (`System & Infra` tab)**
   - Real-time native macOS telemetry for **CPU** (total/user/system/load avg), **RAM** (app/wired/compressed/free, memory pressure, Swap), **Disk** (capacity + IOKit Read/Write throughput), **Thermal State**, **Battery / Power**, and **Uptime**.
   - Live CPU & RAM behavior charts + **Top CPU & Memory Processes** table.
   - Automated **Behavior & Anomaly Tracker** logging sustained CPU spikes, high memory pressure, swap surges, thermal throttling, network spikes, and low disk warnings, plus daily CPU/RAM/Disk summaries.

5. **Rules & Blocklist (`Rules & Blocklist` tab)**
   - Manage blocked IPs, trusted processes (allowlist), and custom threat intelligence IPs.
   - Live preview of the generated macOS `pf` ruleset.

6. **Security Logs (`Security Logs` tab) & Menu Bar Extra**
   - Real-time log of threats, IP changes, Kill Switch triggers, infrastructure anomalies, and blocked IPs with `.txt` export.
   - Native macOS Menu Bar dropdown showing Kill Switch control, live ↓/↑ speed, today's total traffic, and CPU/RAM usage.

## Build & Run

```bash
./build_app.sh
open IPKillSwitch.app
```

You can also open `Package.swift` directly in **Xcode**.

## Distribution Note (Developer ID + Notarization)

Because this app inspects system-wide processes (`lsof`, `nettop`, `codesign`) and manages macOS Packet Filter (`pfctl`), it operates outside the Mac App Store Sandbox and should be distributed directly using **Developer ID Application** signing + Apple **Notarization** (`notarytool`).
