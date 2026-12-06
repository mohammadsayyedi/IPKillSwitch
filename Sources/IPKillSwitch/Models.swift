import Foundation

enum AppInfo {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.3.0"
    }

    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "9"
    }

    static var fullVersion: String {
        "v\(version) (\(build))"
    }

    static func flagEmoji(for countryCode: String) -> String {
        let upper = countryCode.uppercased()
        guard upper.count == 2 else { return "" }
        let base: UInt32 = 127397
        var scalarView = String.UnicodeScalarView()
        for scalar in upper.unicodeScalars {
            guard scalar.value >= 65 && scalar.value <= 90,
                  let flagScalar = UnicodeScalar(base + scalar.value) else { return "" }
            scalarView.append(flagScalar)
        }
        return String(scalarView)
    }
}

enum MenuBarDisplayStyle: String, Codable, CaseIterable, Identifiable {
    case flagAndIP
    case flagOnly
    case ipOnly
    case iconOnly

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.flagAndIP, .persian): return "پرچم + IP"
        case (.flagAndIP, .english): return "Flag + IP"
        case (.flagOnly, .persian): return "فقط پرچم"
        case (.flagOnly, .english): return "Flag Only"
        case (.ipOnly, .persian): return "فقط IP"
        case (.ipOnly, .english): return "IP Only"
        case (.iconOnly, .persian): return "فقط آیکون"
        case (.iconOnly, .english): return "Icon Only"
        }
    }
}

enum WidgetLayerMode: String, Codable, CaseIterable, Identifiable {
    case desktop
    case floating

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.desktop, .persian): return "روی دسکتاپ"
        case (.desktop, .english): return "On Desktop"
        case (.floating, .persian): return "همیشه رو (شناور)"
        case (.floating, .english): return "Always on Top"
        }
    }
}

enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case persian = "fa"
    case english = "en"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .persian: return "فارسی"
        case .english: return "English"
        }
    }
    var isRTL: Bool { self == .persian }
}

enum ProtectionState: String, Codable {
    case disarmed
    case armed
    case triggered
}

enum IPEventType: String, Codable, CaseIterable {
    case initial
    case publicIPChanged
    case localIPChanged
    case wifiChanged
    case gatewayChanged
    case dnsChanged
    case vpnDropped
    case killSwitchTriggered
    case restored
    case manualCheck

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.initial, .persian): return "ثبت اولیه"
        case (.initial, .english): return "Initial Snapshot"
        case (.publicIPChanged, .persian): return "تغییر IP عمومی"
        case (.publicIPChanged, .english): return "Public IP Changed"
        case (.localIPChanged, .persian): return "تغییر IP داخلی"
        case (.localIPChanged, .english): return "Local IP Changed"
        case (.wifiChanged, .persian): return "تغییر شبکه Wi-Fi"
        case (.wifiChanged, .english): return "Wi-Fi Changed"
        case (.gatewayChanged, .persian): return "تغییر روتر / Gateway"
        case (.gatewayChanged, .english): return "Gateway Changed"
        case (.dnsChanged, .persian): return "تغییر / نشت DNS"
        case (.dnsChanged, .english): return "DNS Changed / Leak"
        case (.vpnDropped, .persian): return "قطع شدن VPN"
        case (.vpnDropped, .english): return "VPN Dropped"
        case (.killSwitchTriggered, .persian): return "اجرای کیل سوییچ"
        case (.killSwitchTriggered, .english): return "Kill Switch Triggered"
        case (.restored, .persian): return "بازگردانی شبکه"
        case (.restored, .english): return "Network Restored"
        case (.manualCheck, .persian): return "بررسی دستی"
        case (.manualCheck, .english): return "Manual Check"
        }
    }

    var symbolName: String {
        switch self {
        case .initial: return "flag.fill"
        case .publicIPChanged: return "globe.badge.chevron.backward"
        case .localIPChanged: return "network"
        case .wifiChanged: return "wifi"
        case .gatewayChanged: return "point.3.connected.trianglepath.dotted"
        case .dnsChanged: return "server.rack"
        case .vpnDropped: return "lock.slash.fill"
        case .killSwitchTriggered: return "exclamationmark.shield.fill"
        case .restored: return "checkmark.shield.fill"
        case .manualCheck: return "arrow.clockwise"
        }
    }
}

struct NetworkSnapshot: Equatable {
    var publicIP: String = "—"
    var localIP: String = "—"
    var gatewayIP: String = "—"
    var dnsServers: [String] = []
    var wifiSSID: String = "—"
    var interfaceName: String = "—"
    var vpnActive: Bool = false
    var vpnInterfaces: [String] = []
    var isp: String = ""
    var country: String = ""
    var countryCode: String = ""
    var city: String = ""
    var timestamp: Date = Date()

    var countryFlag: String {
        AppInfo.flagEmoji(for: countryCode)
    }

    var dnsSummary: String {
        dnsServers.isEmpty ? "—" : dnsServers.prefix(3).joined(separator: ", ")
    }

    var locationSummary: String {
        let parts = [city, country].filter { !$0.isEmpty }
        return parts.joined(separator: ", ")
    }
}

struct IPArchiveEntry: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var publicIP: String
    var previousPublicIP: String?
    var localIP: String
    var gatewayIP: String?
    var dnsServers: [String]?
    var wifiSSID: String
    var interfaceName: String
    var vpnActive: Bool
    var isp: String?
    var location: String?
    var countryCode: String?
    var eventType: IPEventType
    var killSwitchTriggered: Bool
    var actionsTaken: [String]
    var note: String?
}

struct KillTargetApp: Codable, Identifiable, Hashable {
    var id: String { bundleIdentifier }
    var name: String
    var bundleIdentifier: String
}

struct AppSettings: Codable, Equatable {
    var schemaVersion: Int = 2

    // Triggers
    var triggerOnPublicIPChange: Bool = true
    var triggerOnLocalIPChange: Bool = true
    var triggerOnWiFiChange: Bool = true
    var triggerOnGatewayChange: Bool = true
    var triggerOnDNSChange: Bool = true
    var triggerOnVPNDrop: Bool = false
    var checkIntervalSeconds: Double = 5.0

    // Actions & Security Hardening
    var actionBlockFirewall: Bool = true
    var allowLANInFirewall: Bool = true
    var strictVPNOnlyMode: Bool = false
    var blockIPv6InFirewall: Bool = true
    var flushStatesAndDNS: Bool = true
    var requireTouchIDToUnlock: Bool = false
    var actionTurnOffWiFi: Bool = true
    var actionKillApps: Bool = false
    var actionSoundAndNotification: Bool = true

    // Targets & Whitelists
    var targetApps: [KillTargetApp] = []
    var trustedPublicIPs: [String] = []
    var trustedWiFiSSIDs: [String] = []

    // Always-On & System
    var autoArmOnLaunch: Bool = false
    var hideDockWhenClosed: Bool = true

    // Desktop Widget
    var showDesktopWidget: Bool = true
    var widgetLayerMode: WidgetLayerMode = .desktop
    var widgetPosX: Double? = nil
    var widgetPosY: Double? = nil

    // UI
    var menuBarDisplayStyle: MenuBarDisplayStyle = .flagAndIP
    var language: AppLanguage = .persian

    // Site Reachability / Ping & External DNS Leak Test
    var pingSites: [PingSiteTarget] = PingSiteTarget.defaults
    var autoCheckSitesOnIPChange: Bool = true
    var autoCheckDNSLeakOnIPChange: Bool = true
    var triggerOnExternalDNSLeak: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
        triggerOnPublicIPChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnPublicIPChange) ?? true
        triggerOnLocalIPChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnLocalIPChange) ?? true
        triggerOnWiFiChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnWiFiChange) ?? true
        triggerOnGatewayChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnGatewayChange) ?? true
        triggerOnDNSChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnDNSChange) ?? true
        triggerOnVPNDrop = try c.decodeIfPresent(Bool.self, forKey: .triggerOnVPNDrop) ?? false
        checkIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .checkIntervalSeconds) ?? 5.0
        actionBlockFirewall = try c.decodeIfPresent(Bool.self, forKey: .actionBlockFirewall) ?? true
        allowLANInFirewall = try c.decodeIfPresent(Bool.self, forKey: .allowLANInFirewall) ?? true
        strictVPNOnlyMode = try c.decodeIfPresent(Bool.self, forKey: .strictVPNOnlyMode) ?? false
        blockIPv6InFirewall = try c.decodeIfPresent(Bool.self, forKey: .blockIPv6InFirewall) ?? true
        flushStatesAndDNS = try c.decodeIfPresent(Bool.self, forKey: .flushStatesAndDNS) ?? true
        requireTouchIDToUnlock = try c.decodeIfPresent(Bool.self, forKey: .requireTouchIDToUnlock) ?? false
        actionTurnOffWiFi = try c.decodeIfPresent(Bool.self, forKey: .actionTurnOffWiFi) ?? true
        actionKillApps = try c.decodeIfPresent(Bool.self, forKey: .actionKillApps) ?? false
        actionSoundAndNotification = try c.decodeIfPresent(Bool.self, forKey: .actionSoundAndNotification) ?? true
        targetApps = try c.decodeIfPresent([KillTargetApp].self, forKey: .targetApps) ?? []
        trustedPublicIPs = try c.decodeIfPresent([String].self, forKey: .trustedPublicIPs) ?? []
        trustedWiFiSSIDs = try c.decodeIfPresent([String].self, forKey: .trustedWiFiSSIDs) ?? []
        autoArmOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoArmOnLaunch) ?? false
        hideDockWhenClosed = try c.decodeIfPresent(Bool.self, forKey: .hideDockWhenClosed) ?? true
        showDesktopWidget = try c.decodeIfPresent(Bool.self, forKey: .showDesktopWidget) ?? true
        widgetLayerMode = try c.decodeIfPresent(WidgetLayerMode.self, forKey: .widgetLayerMode) ?? .desktop
        widgetPosX = try c.decodeIfPresent(Double.self, forKey: .widgetPosX)
        widgetPosY = try c.decodeIfPresent(Double.self, forKey: .widgetPosY)
        menuBarDisplayStyle = try c.decodeIfPresent(MenuBarDisplayStyle.self, forKey: .menuBarDisplayStyle) ?? .flagAndIP
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .persian
        pingSites = try c.decodeIfPresent([PingSiteTarget].self, forKey: .pingSites) ?? PingSiteTarget.defaults
        autoCheckSitesOnIPChange = try c.decodeIfPresent(Bool.self, forKey: .autoCheckSitesOnIPChange) ?? true
        autoCheckDNSLeakOnIPChange = try c.decodeIfPresent(Bool.self, forKey: .autoCheckDNSLeakOnIPChange) ?? true
        triggerOnExternalDNSLeak = try c.decodeIfPresent(Bool.self, forKey: .triggerOnExternalDNSLeak) ?? false
    }
}

struct L10n {
    let lang: AppLanguage

    func t(_ fa: String, _ en: String) -> String {
        lang == .persian ? fa : en
    }
}
