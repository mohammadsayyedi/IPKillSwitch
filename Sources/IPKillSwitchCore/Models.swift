import Foundation

// MARK: - Language

public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case persian = "fa"
    case english = "en"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .persian: return "فارسی"
        case .english: return "English"
        }
    }
    public var isRTL: Bool { self == .persian }
}

public struct L10n: Sendable {
    public let lang: AppLanguage
    public init(lang: AppLanguage) { self.lang = lang }

    public func t(_ fa: String, _ en: String) -> String {
        lang == .persian ? fa : en
    }
}

// MARK: - Protection

public enum ProtectionState: String, Codable, Sendable {
    case disarmed
    case armed
    case triggered
}

/// How protection works while armed.
///
/// * `vpnLock`: preventive. From the moment of arming, pf only lets traffic leave
///   through the VPN tunnel or to the VPN server. If the VPN drops, nothing can
///   leak because there is no allowed path. This is the only zero-leak mode.
/// * `reactive`: detective. Traffic flows normally; when a change is detected the
///   kill switch blocks everything. There is an unavoidable detection window.
public enum ProtectionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case vpnLock
    case reactive

    public var id: String { rawValue }

    public func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.vpnLock, .persian): return "قفل VPN (بدون نشت)"
        case (.vpnLock, .english): return "VPN Lock (zero leak)"
        case (.reactive, .persian): return "واکنشی (تشخیص تغییر)"
        case (.reactive, .english): return "Reactive (detect & block)"
        }
    }
}

// MARK: - Events

public enum IPEventType: String, Codable, CaseIterable, Sendable {
    case initial
    case publicIPChanged
    case localIPChanged
    case wifiChanged
    case vpnDropped
    case ipv6Leak
    case firewallTampered
    case killSwitchTriggered
    case armed
    case restored
    case manualCheck

    public func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.initial, .persian): return "ثبت اولیه"
        case (.initial, .english): return "Initial Snapshot"
        case (.publicIPChanged, .persian): return "تغییر IP عمومی"
        case (.publicIPChanged, .english): return "Public IP Changed"
        case (.localIPChanged, .persian): return "تغییر شبکه داخلی"
        case (.localIPChanged, .english): return "Local Network Changed"
        case (.wifiChanged, .persian): return "تغییر شبکه Wi-Fi"
        case (.wifiChanged, .english): return "Wi-Fi Changed"
        case (.vpnDropped, .persian): return "قطع شدن VPN"
        case (.vpnDropped, .english): return "VPN Dropped"
        case (.ipv6Leak, .persian): return "نشت IPv6"
        case (.ipv6Leak, .english): return "IPv6 Leak"
        case (.firewallTampered, .persian): return "دستکاری فایروال"
        case (.firewallTampered, .english): return "Firewall Tampered"
        case (.killSwitchTriggered, .persian): return "اجرای کیل سوییچ"
        case (.killSwitchTriggered, .english): return "Kill Switch Triggered"
        case (.armed, .persian): return "فعال‌سازی محافظت"
        case (.armed, .english): return "Protection Armed"
        case (.restored, .persian): return "بازگردانی شبکه"
        case (.restored, .english): return "Network Restored"
        case (.manualCheck, .persian): return "بررسی دستی"
        case (.manualCheck, .english): return "Manual Check"
        }
    }

    public var symbolName: String {
        switch self {
        case .initial: return "flag.fill"
        case .publicIPChanged: return "globe.badge.chevron.backward"
        case .localIPChanged: return "network"
        case .wifiChanged: return "wifi"
        case .vpnDropped: return "lock.slash.fill"
        case .ipv6Leak: return "drop.triangle.fill"
        case .firewallTampered: return "hammer.fill"
        case .killSwitchTriggered: return "exclamationmark.shield.fill"
        case .armed: return "lock.shield.fill"
        case .restored: return "checkmark.shield.fill"
        case .manualCheck: return "arrow.clockwise"
        }
    }
}

// MARK: - Network snapshot

/// Everything observed about the network at one moment.
/// Optional fields are `nil` when the value is unknown; unknown values never
/// count as a change, which removes a whole class of false triggers.
public struct NetworkSnapshot: Codable, Equatable, Sendable {
    public var publicIPv4: String?
    public var publicIPv6: String?
    /// IPv4 address of the physical interface (Wi-Fi / Ethernet), not the tunnel.
    public var localIP: String?
    public var physicalInterface: String?
    public var routerIP: String?
    /// Interface the kernel would use right now to reach the IPv4 / IPv6 internet.
    public var egressInterfaceV4: String?
    public var egressInterfaceV6: String?
    public var wifiDevice: String?
    public var wifiPowerOn: Bool?
    public var wifiSSID: String?
    public var vpnInterfaces: [String] = []
    /// VPN server addresses published by macOS for the active VPN services.
    public var vpnServerAddresses: [String] = []
    public var isp: String = ""
    public var country: String = ""
    public var city: String = ""
    public var timestamp: Date = Date()

    public init() {}

    /// A VPN carries the default route when the IPv4 egress interface is a tunnel.
    public var vpnActive: Bool {
        guard let egress = egressInterfaceV4 ?? egressInterfaceV6 else { return false }
        return IPAddressTools.isTunnelInterface(egress)
    }

    /// The VPN carries IPv4 but IPv6 still leaves through a physical interface.
    public var ipv6LeakSuspected: Bool {
        guard vpnActive, let v6 = egressInterfaceV6 else { return false }
        return !IPAddressTools.isTunnelInterface(v6)
    }

    /// The tunnel that currently carries the default route, if any.
    public var activeTunnel: String? {
        if let v4 = egressInterfaceV4, IPAddressTools.isTunnelInterface(v4) { return v4 }
        if let v6 = egressInterfaceV6, IPAddressTools.isTunnelInterface(v6) { return v6 }
        return nil
    }

    public var publicIP: String { publicIPv4 ?? publicIPv6 ?? "—" }
    public var localIPDisplay: String { localIP ?? "—" }
    public var interfaceDisplay: String { egressInterfaceV4 ?? physicalInterface ?? "—" }

    public var locationSummary: String {
        [city, country].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    public func wifiDisplay(_ l10n: L10n) -> String {
        if wifiPowerOn == false { return l10n.t("Wi-Fi خاموش", "Wi-Fi Off") }
        if let ssid = wifiSSID { return ssid }
        if wifiDevice == nil { return "—" }
        return l10n.t("نام شبکه نامشخص", "SSID unavailable")
    }
}

// MARK: - Archive

public struct IPArchiveEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID = UUID()
    public var timestamp: Date = Date()
    public var publicIP: String
    public var publicIPv6: String?
    public var previousPublicIP: String?
    public var localIP: String
    public var wifiSSID: String
    public var interfaceName: String
    public var vpnActive: Bool
    public var isp: String?
    public var location: String?
    public var eventType: IPEventType
    public var killSwitchTriggered: Bool
    public var actionsTaken: [String]
    public var note: String?

    public init(
        timestamp: Date = Date(),
        publicIP: String,
        publicIPv6: String? = nil,
        previousPublicIP: String?,
        localIP: String,
        wifiSSID: String,
        interfaceName: String,
        vpnActive: Bool,
        isp: String?,
        location: String?,
        eventType: IPEventType,
        killSwitchTriggered: Bool,
        actionsTaken: [String],
        note: String?
    ) {
        self.timestamp = timestamp
        self.publicIP = publicIP
        self.publicIPv6 = publicIPv6
        self.previousPublicIP = previousPublicIP
        self.localIP = localIP
        self.wifiSSID = wifiSSID
        self.interfaceName = interfaceName
        self.vpnActive = vpnActive
        self.isp = isp
        self.location = location
        self.eventType = eventType
        self.killSwitchTriggered = killSwitchTriggered
        self.actionsTaken = actionsTaken
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case id, timestamp, publicIP, publicIPv6, previousPublicIP, localIP, wifiSSID, interfaceName
        case vpnActive, isp, location, eventType, killSwitchTriggered, actionsTaken, note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
        publicIP = try c.decodeIfPresent(String.self, forKey: .publicIP) ?? "—"
        publicIPv6 = try c.decodeIfPresent(String.self, forKey: .publicIPv6)
        previousPublicIP = try c.decodeIfPresent(String.self, forKey: .previousPublicIP)
        localIP = try c.decodeIfPresent(String.self, forKey: .localIP) ?? "—"
        wifiSSID = try c.decodeIfPresent(String.self, forKey: .wifiSSID) ?? "—"
        interfaceName = try c.decodeIfPresent(String.self, forKey: .interfaceName) ?? "—"
        vpnActive = try c.decodeIfPresent(Bool.self, forKey: .vpnActive) ?? false
        isp = try c.decodeIfPresent(String.self, forKey: .isp)
        location = try c.decodeIfPresent(String.self, forKey: .location)
        // Unknown event types from a newer version must not make the whole archive unreadable.
        let rawEvent = try c.decodeIfPresent(String.self, forKey: .eventType) ?? IPEventType.manualCheck.rawValue
        eventType = IPEventType(rawValue: rawEvent) ?? .manualCheck
        killSwitchTriggered = try c.decodeIfPresent(Bool.self, forKey: .killSwitchTriggered) ?? false
        actionsTaken = try c.decodeIfPresent([String].self, forKey: .actionsTaken) ?? []
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

public struct KillTargetApp: Codable, Identifiable, Hashable, Sendable {
    public var id: String { bundleIdentifier }
    public var name: String
    public var bundleIdentifier: String

    public init(name: String, bundleIdentifier: String) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
    }
}

// MARK: - Settings

public struct AppSettings: Codable, Equatable, Sendable {
    /// Bumped when defaults change in a way that needs a migration of saved settings.
    public static let currentSchemaVersion = 2
    public var schemaVersion: Int = AppSettings.currentSchemaVersion

    // Mode
    public var protectionMode: ProtectionMode = .vpnLock

    // Triggers
    public var triggerOnPublicIPChange: Bool = true
    public var triggerOnLocalIPChange: Bool = true
    public var triggerOnWiFiChange: Bool = true
    public var triggerOnVPNDrop: Bool = true
    public var checkIntervalSeconds: Double = 5.0

    // Actions
    public var actionBlockFirewall: Bool = true
    public var allowLANInFirewall: Bool = true
    public var actionTurnOffWiFi: Bool = true
    public var actionKillApps: Bool = false
    public var actionSoundAndNotification: Bool = true

    // VPN lock
    /// Extra VPN server addresses (IPs) the user trusts in addition to the auto-detected ones.
    public var vpnEndpoints: [String] = []
    public var autoDetectVPNEndpoints: Bool = true
    /// Keep the pf lock in place across reboots (via the boot guard LaunchDaemon).
    public var persistLockAcrossReboot: Bool = true

    // Targets & Whitelists
    public var targetApps: [KillTargetApp] = []
    /// Exact IPs or CIDR ranges (e.g. 185.1.2.0/24, 2a01:4f8::/64).
    public var trustedPublicIPs: [String] = []
    public var trustedWiFiSSIDs: [String] = []

    // Always-On & System
    public var autoArmOnLaunch: Bool = false
    public var hideDockWhenClosed: Bool = true

    // Privacy
    /// Look up ISP and location of the public IP via ipwho.is.
    public var fetchGeoInfo: Bool = true

    // UI
    public var language: AppLanguage = .persian

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, protectionMode
        case triggerOnPublicIPChange, triggerOnLocalIPChange, triggerOnWiFiChange, triggerOnVPNDrop, checkIntervalSeconds
        case actionBlockFirewall, allowLANInFirewall, actionTurnOffWiFi, actionKillApps, actionSoundAndNotification
        case vpnEndpoints, autoDetectVPNEndpoints, persistLockAcrossReboot
        case targetApps, trustedPublicIPs, trustedWiFiSSIDs
        case autoArmOnLaunch, hideDockWhenClosed, fetchGeoInfo, language
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        let storedSchema = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        schemaVersion = AppSettings.currentSchemaVersion
        protectionMode = try c.decodeIfPresent(ProtectionMode.self, forKey: .protectionMode) ?? d.protectionMode
        triggerOnPublicIPChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnPublicIPChange) ?? d.triggerOnPublicIPChange
        triggerOnLocalIPChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnLocalIPChange) ?? d.triggerOnLocalIPChange
        triggerOnWiFiChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnWiFiChange) ?? d.triggerOnWiFiChange
        triggerOnVPNDrop = try c.decodeIfPresent(Bool.self, forKey: .triggerOnVPNDrop) ?? d.triggerOnVPNDrop
        checkIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .checkIntervalSeconds) ?? d.checkIntervalSeconds
        actionBlockFirewall = try c.decodeIfPresent(Bool.self, forKey: .actionBlockFirewall) ?? d.actionBlockFirewall
        allowLANInFirewall = try c.decodeIfPresent(Bool.self, forKey: .allowLANInFirewall) ?? d.allowLANInFirewall
        actionTurnOffWiFi = try c.decodeIfPresent(Bool.self, forKey: .actionTurnOffWiFi) ?? d.actionTurnOffWiFi
        actionKillApps = try c.decodeIfPresent(Bool.self, forKey: .actionKillApps) ?? d.actionKillApps
        actionSoundAndNotification = try c.decodeIfPresent(Bool.self, forKey: .actionSoundAndNotification) ?? d.actionSoundAndNotification
        vpnEndpoints = try c.decodeIfPresent([String].self, forKey: .vpnEndpoints) ?? d.vpnEndpoints
        autoDetectVPNEndpoints = try c.decodeIfPresent(Bool.self, forKey: .autoDetectVPNEndpoints) ?? d.autoDetectVPNEndpoints
        persistLockAcrossReboot = try c.decodeIfPresent(Bool.self, forKey: .persistLockAcrossReboot) ?? d.persistLockAcrossReboot
        targetApps = try c.decodeIfPresent([KillTargetApp].self, forKey: .targetApps) ?? d.targetApps
        trustedPublicIPs = try c.decodeIfPresent([String].self, forKey: .trustedPublicIPs) ?? d.trustedPublicIPs
        trustedWiFiSSIDs = try c.decodeIfPresent([String].self, forKey: .trustedWiFiSSIDs) ?? d.trustedWiFiSSIDs
        autoArmOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoArmOnLaunch) ?? d.autoArmOnLaunch
        hideDockWhenClosed = try c.decodeIfPresent(Bool.self, forKey: .hideDockWhenClosed) ?? d.hideDockWhenClosed
        fetchGeoInfo = try c.decodeIfPresent(Bool.self, forKey: .fetchGeoInfo) ?? d.fetchGeoInfo
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? d.language

        // v1 -> v2: v1 shipped with "VPN drop" off by default, which let a dropped
        // VPN go unnoticed. Settings saved by v1 get the safe default.
        if storedSchema < 2 {
            triggerOnVPNDrop = true
        }
    }

    /// Clamped polling interval used while armed.
    public var effectiveArmedInterval: Double { max(2.0, checkIntervalSeconds) }
    /// Polling interval while disarmed; public IP services are not hammered for logging only.
    public var effectiveIdleInterval: Double { max(30.0, checkIntervalSeconds) }
}
