# IPKillSwitch for macOS

A native macOS SwiftUI **Network Kill Switch** and **Outbound Threat / Trojan & Bot Monitor**.

## Features

1. **Kill Switch & Network Guard (`Kill Switch` tab)**
   - Live Public IP, Geolocation, and ISP monitoring.
   - Real-time VPN tunnel & default-route monitoring (`NWPathMonitor` + IPv4 routing table verification for full-tunnel and `0/1` + `128.0/1` split-default VPNs on `utun*`, `ipsec*`, `ppp*`, `wg*`, `tun*`, `tap*`).
   - One-click **Activate Kill Switch** / **Restore Network** powered by macOS Packet Filter (`pfctl`) with an attached `com.ipkillswitch` anchor (preserving `com.apple/*`) and immediate state flushing (`pfctl -F states`).
   - **Auto-Protect** + optional **Instant Passwordless PF Helper** (`/usr/local/libexec/ipkillswitch-pf` + scoped `/etc/sudoers.d/ipkillswitch`) so the Kill Switch triggers immediately when your VPN drops without waiting for an interactive password dialog.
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
