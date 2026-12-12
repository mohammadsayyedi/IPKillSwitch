# IP Kill Switch for macOS

A lightweight, security-hardened, native macOS SwiftUI application that monitors your **public IP**, **local IP**, **Wi-Fi network (SSID)**, **Gateway**, **DNS servers**, and **VPN interfaces** in real time—and instantly triggers a configurable kill switch on any unexpected change or drop.

Built with Swift and SwiftUI, designed to run quietly in the macOS menu bar and on your desktop, with full **English** and **Persian (فارسی / RTL)** interface support.

---

## Features

### Real-Time Network & Leak Monitoring
- **Public IP & Geolocation**: Tracks your public IP, ISP, city, and country with configurable check intervals (2s–30s).
- **Instant Local Network & Wi-Fi Detection**: Uses `NWPathMonitor` and `CoreWLAN` to detect Wi-Fi SSID switches and local IP/interface changes in milliseconds.
- **Gateway & Real External DNS Leak Detection**: Real-time monitoring of the default router (`State:/Network/Global/IPv4`) and active macOS DNS servers (`State:/Network/Global/DNS`), plus a built-in **External DNS Leak Test** (like `dnsleaktest.com`) that identifies the actual external DNS resolvers, their countries/ISPs, warns on mismatches or Iranian DNS leaks on foreign IPs, and can optionally trigger the Kill Switch automatically.
- **VPN & System Proxy Drop Detection**: Watches `utun`, `ppp`, `ipsec`, and `wg` tunnels as well as macOS System Proxy (`SOCKS5` / `HTTP` / `HTTPS`) for non-TUN V2Ray, Clash, and Sing-box setups.
- **IP Reputation / Fraud Score**: Identifies whether your current IP is Residential, Mobile, Datacenter/Hosting, or Proxy/VPN with a 0–100 risk score and Cloudflare/banking sensitivity warnings.
- **Quick Leak Audit (IPv6 / Proxy Match / Open Ports)**: One-click dashboard audit verifying IPv6 leak protection, System Proxy ↔ Public IP consistency, and LAN-exposed (`0.0.0.0`) listening ports.
- **Monitor-Only Alerts (Even When Disarmed)**: Optional visual banner, macOS notification, and sound alert whenever your Public IP or country changes without cutting internet.

### Zero-Leak Security & Kill Switch Actions
- **Strict VPN-Only Firewall Mode (`pf`)**: Kernel-level packet filtering that allows traffic only through active VPN tunnel interfaces (`utun*`, `ppp*`, `wg*`), DHCP, and optionally LAN—blocking any leak outside the tunnel.
- **Instant `pf` Firewall Cutoff (`<20ms`)**: Optional one-click passwordless `/etc/sudoers.d/ipkillswitch` setup for instantaneous firewall activation without password prompts, with optional LAN allowlist.
- **Active State Flush & DNS Cache Clear**: Runs `pfctl -F states` to terminate existing open TCP/UDP sockets immediately and flushes macOS DNS cache (`dscacheutil` / `mDNSResponder`).
- **IPv6 Leak Blocking**: Blocks IPv6 traffic (`block drop quick inet6 all`) by default to prevent IPv6 leaks on corporate/public Wi-Fi networks.
- **Wi-Fi Power-Off, App Force-Quit & Smart Auto-Restore**: Instantly turns off Wi-Fi and force-quits selected apps, with optional **Smart Auto-Restore** to automatically unlock the firewall, re-arm protection, and relaunch closed apps when your VPN/Proxy or trusted IP returns.
- **Touch ID / Biometric Lock**: Optionally requires Touch ID, Apple Watch, or macOS password (`LocalAuthentication`) to restore network access, disarm protection, or modify settings.

### Menu Bar, Desktop Widget, Site Ping & Traffic Monitor
- **Site Reachability / Ping Checker**: Tests customizable lists of Iranian (Digikala, Snapp, Divar, Torob, Aparat, Shaparak, Bank Mellat) and Global (Google, GitHub, Telegram, YouTube, ChatGPT) websites to instantly see which sites are open, geo-blocked (`403`/`451`), or unreachable from your current IP—with latency in `ms` and optional auto-check on IP change.
- **Live Menu Bar Status**: Displays country flag and/or public IP directly in the macOS menu bar (4 display modes: Flag + IP, Flag Only, IP Only, Icon Only) and switches to `LOCKED` when triggered.
- **Native Desktop Widget**: Glassy, draggable desktop widget displaying live flag, IP, Wi-Fi, Gateway, DNS, and VPN status with one-click Lock/Restore—supports Desktop-level and Always-on-Top floating modes.
- **Per-App Network Traffic & Live Ping Stability Sparkline**: Live download/upload speed chart side-by-side with a real-time ICMP ping, jitter, packet loss, and session uptime chart to compare VPN server stability.
- **Outbound Threat, Trojan & Bot Monitor (`Threats & Bots` Tab)**: Real-time scanner of all active outbound TCP/UDP connections (`lsof` + `nettop` + `proc_pidpath` + parallel `codesign` + background Reverse DNS) with a 0–100 heuristic threat scoring engine that flags unsigned/tampered binaries, suspicious execution paths (`/tmp`, hidden folders, `Downloads`), known malware/C2/RAT ports, high-upload data exfiltration, and bot-like beaconing—with one-click **Block IP (`pfctl`)**, **Kill Process**, **Reveal Binary**, and **Trust Process**.
- **Daily Bandwidth & Average Speed Tracker (`System & Daily` Tab)**: Persistent 90-day daily history (stored in `~/Library/Application Support/IPKillSwitch/telemetry_history.json`) using 64-bit `NET_RT_IFLIST2` counters—tracks daily Download, Upload, Overall & Active Average Speed, Peak Speed, 24-hour breakdown charts, multi-day comparisons (`7/14/30/All`), and **CSV export**.
- **System Infrastructure & Behavior Monitor (`System & Daily` Tab)**: Real-time native macOS telemetry for **CPU**, **RAM & Swap** (with Memory Pressure), **Disk space & IOKit Read/Write I/O**, **Thermal state**, **Battery/Power**, **Uptime**, and **Top CPU/Memory Processes**, plus an automated **Behavior & Anomaly Timeline** (CPU spikes, RAM pressure, swap surges, thermal throttling, network spikes, low disk) and daily infrastructure summaries.
- **GitHub Releases Auto-Updater**: Automatic and on-demand update checking with one-click **Auto-Install & Relaunch** directly from Settings.

### Always-On, Archive & Backup
- **IP & Event Archive**: Persistent history of IP snapshots, network switches, DNS/Gateway changes, and kill switch events with search, filtering, and **CSV / JSON export**.
- **Whitelists**: Configure trusted public IPs and trusted Wi-Fi SSIDs.
- **Always-On LaunchAgent**: Auto-start at login with macOS Keep-Alive, hide Dock icon when closed, auto-arm on launch, and immediate check on wake-from-sleep.
- **Persistent Settings & Backup**: Stored outside the `.app` bundle in `~/Library/Application Support/IPKillSwitch/` with Export/Import backup support so settings survive updates.
- **Bilingual UI**: Full English and Persian (فارسی, RTL) support.

---

## Requirements

- **macOS 13.0 (Ventura)** or later
- Apple Silicon (`arm64`) for the prebuilt release binary (or build from source with Swift 5.9+)

---

## Installation

### Option 1: Download Prebuilt Release (Recommended)

1. Download `IPKillSwitch-v2.4.0-macOS-arm64.zip` from the [Releases](https://github.com/mohammadsayyedi/IPKillSwitch/releases) page.
2. Unzip and move `IPKillSwitch.app` to `/Applications/`.
3. Since the binary is ad-hoc signed, remove the macOS quarantine attribute before first launch if prompted by Gatekeeper:
   ```bash
   xattr -cr /Applications/IPKillSwitch.app
   ```

### Option 2: Build from Source

```bash
git clone https://github.com/mohammadsayyedi/IPKillSwitch.git
cd IPKillSwitch
./build_app.sh
```

This generates `AppIcon.icns`, compiles all Swift sources into `IPKillSwitch.app`, ad-hoc signs the app bundle, and produces a versioned archive in `releases/`.

---

## Emergency Network Restore

If the `pf` firewall remains active or Wi-Fi is disabled and you want to restore connectivity from the terminal, run:

```bash
./restore_network.sh
```

This reloads the default `/etc/pf.conf` ruleset and turns Wi-Fi back on.

---

## Project Structure

```text
IPKillSwitch/
├── Package.swift
├── VERSION
├── build_app.sh                  # Builds IPKillSwitch.app and versioned release zip
├── generate_icon.swift           # Programmatically generates AppIcon.icns
├── restore_network.sh            # Emergency script to reset pf firewall & Wi-Fi
└── Sources/IPKillSwitch/
    ├── IPKillSwitchApp.swift
    ├── AppCoordinator.swift
    ├── KillSwitchEngine.swift
    ├── NetworkInspector.swift
    ├── DNSLeakTester.swift
    ├── SitePingMonitor.swift
    ├── TrafficMonitor.swift
    ├── BiometricAuth.swift
    ├── LaunchAgentManager.swift
    ├── DesktopWidgetController.swift
    ├── Models.swift
    ├── DashboardView.swift
    ├── DesktopWidgetView.swift
    ├── MenuBarView.swift
    ├── SitePingView.swift
    ├── TrafficView.swift
    ├── SettingsView.swift
    └── ArchiveView.swift
```

---

## License

This project is licensed under the [MIT License](LICENSE).
