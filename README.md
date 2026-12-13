# IPKillSwitch for macOS

A native macOS SwiftUI **Network Kill Switch** and **Outbound Threat / Trojan & Bot Monitor**.

## Features

1. **Activity Map & Live Process Trace (`Activity Map` tab)**
   - Real-time **Trace-style interactive node-link diagram** showing exactly what any running macOS application or process is doing **both inside your system and on the internet**.
   - **Processes Sidebar**: live searchable list of running apps and processes with native macOS app icons, PIDs, active connection badges, and live activity sparklines.
   - **Interactive Activity Map Canvas**: animated curved Bézier connections from the selected process to:
     - **Internet / Network** endpoints (`TCP transfer`, `UDP transfer`, `Listen`, resolved hostnames, Firewall blocked/suspicious alerts)
     - **Local System** targets (`Read`, `Write`, `Read/Write` files, Unix IPC sockets, OS pipes, and spawned **Child Processes**)
   - **Scope & Category Filtering**: switch between `All`, `Internet`, and `System` views, or filter the **Event Log** by `All`, `Firewall`, `Network`, `DNS`, `Files`, `System`, and `Process`.
   - **Instant Actions & Export**: click any diagram node or log row to inspect full details, **Block IP**, **Reveal in Finder**, **Kill Process**, pause live capture, or export the trace log (`.tsv`).

2. **Kill Switch & Network Guard (`Kill Switch` tab)**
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
