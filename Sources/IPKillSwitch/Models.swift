import Foundation

enum AppInfo {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0"
    }

    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "2"
    }

    static var fullVersion: String {
        "v\(version) (\(build))"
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
    var wifiSSID: String = "—"
    var interfaceName: String = "—"
    var vpnActive: Bool = false
    var vpnInterfaces: [String] = []
    var isp: String = ""
    var country: String = ""
    var city: String = ""
    var timestamp: Date = Date()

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
    var wifiSSID: String
    var interfaceName: String
    var vpnActive: Bool
    var isp: String?
    var location: String?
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
    // Triggers
    var triggerOnPublicIPChange: Bool = true
    var triggerOnLocalIPChange: Bool = true
    var triggerOnWiFiChange: Bool = true
    var triggerOnVPNDrop: Bool = false
    var checkIntervalSeconds: Double = 5.0

    // Actions
    var actionBlockFirewall: Bool = true
    var allowLANInFirewall: Bool = true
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

    // UI
    var language: AppLanguage = .persian

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        triggerOnPublicIPChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnPublicIPChange) ?? true
        triggerOnLocalIPChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnLocalIPChange) ?? true
        triggerOnWiFiChange = try c.decodeIfPresent(Bool.self, forKey: .triggerOnWiFiChange) ?? true
        triggerOnVPNDrop = try c.decodeIfPresent(Bool.self, forKey: .triggerOnVPNDrop) ?? false
        checkIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .checkIntervalSeconds) ?? 5.0
        actionBlockFirewall = try c.decodeIfPresent(Bool.self, forKey: .actionBlockFirewall) ?? true
        allowLANInFirewall = try c.decodeIfPresent(Bool.self, forKey: .allowLANInFirewall) ?? true
        actionTurnOffWiFi = try c.decodeIfPresent(Bool.self, forKey: .actionTurnOffWiFi) ?? true
        actionKillApps = try c.decodeIfPresent(Bool.self, forKey: .actionKillApps) ?? false
        actionSoundAndNotification = try c.decodeIfPresent(Bool.self, forKey: .actionSoundAndNotification) ?? true
        targetApps = try c.decodeIfPresent([KillTargetApp].self, forKey: .targetApps) ?? []
        trustedPublicIPs = try c.decodeIfPresent([String].self, forKey: .trustedPublicIPs) ?? []
        trustedWiFiSSIDs = try c.decodeIfPresent([String].self, forKey: .trustedWiFiSSIDs) ?? []
        autoArmOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoArmOnLaunch) ?? false
        hideDockWhenClosed = try c.decodeIfPresent(Bool.self, forKey: .hideDockWhenClosed) ?? true
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .persian
    }
}

struct L10n {
    let lang: AppLanguage

    func t(_ fa: String, _ en: String) -> String {
        lang == .persian ? fa : en
    }
}
