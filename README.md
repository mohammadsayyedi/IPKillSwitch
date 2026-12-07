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

3. **Rules & Blocklist (`Rules & Blocklist` tab)**
   - Manage blocked IPs, trusted processes (allowlist), and custom threat intelligence IPs.
   - Live preview of the generated macOS `pf` ruleset.

4. **Security Logs (`Security Logs` tab) & Menu Bar Extra**
   - Real-time log of threats, IP changes, Kill Switch triggers, and blocked IPs with `.txt` export.
   - Native macOS Menu Bar dropdown for instant status and Kill Switch control.

## Build & Run

```bash
./build_app.sh
open IPKillSwitch.app
```

You can also open `Package.swift` directly in **Xcode**.

## Distribution Note (Developer ID + Notarization)

Because this app inspects system-wide processes (`lsof`, `nettop`, `codesign`) and manages macOS Packet Filter (`pfctl`), it operates outside the Mac App Store Sandbox and should be distributed directly using **Developer ID Application** signing + Apple **Notarization** (`notarytool`).
