import Foundation
import SwiftUI

enum CodeSignatureStatus: Equatable, Hashable {
    case appleSigned
    case developerSigned(authority: String)
    case adHoc
    case unsigned
    case invalid
    case unknown

    var displayName: String {
        switch self {
        case .appleSigned: return "Apple Signed"
        case .developerSigned(let auth): return auth.isEmpty ? "Developer Signed" : auth
        case .adHoc: return "Ad-Hoc Signed"
        case .unsigned: return "Unsigned"
        case .invalid: return "Invalid Signature"
        case .unknown: return "Unknown"
        }
    }

    var isTrustedSignature: Bool {
        switch self {
        case .appleSigned, .developerSigned: return true
        default: return false
        }
    }

    var color: Color {
        switch self {
        case .appleSigned: return .green
        case .developerSigned: return .blue
        case .adHoc: return .orange
        case .unsigned, .invalid: return .red
        case .unknown: return .secondary
        }
    }
}

enum ThreatLevel: String, CaseIterable, Comparable, Codable {
    case safe = "Safe"
    case low = "Low"
    case suspicious = "Suspicious"
    case critical = "Critical"

    var rank: Int {
        switch self {
        case .safe: return 0
        case .low: return 1
        case .suspicious: return 2
        case .critical: return 3
        }
    }

    static func < (lhs: ThreatLevel, rhs: ThreatLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    var color: Color {
        switch self {
        case .safe: return .green
        case .low: return .blue
        case .suspicious: return .orange
        case .critical: return .red
        }
    }

    var icon: String {
        switch self {
        case .safe: return "checkmark.shield.fill"
        case .low: return "info.circle.fill"
        case .suspicious: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }
}

struct ThreatReason: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let detail: String
    let points: Int
}

struct NetworkConnection: Identifiable, Hashable {
    let id: String // "\(pid)-\(protocolType)-\(remoteIP):\(remotePort)"
    let pid: Int32
    let processName: String
    let executablePath: String
    let user: String
    let protocolType: String // TCP / UDP
    let localEndpoint: String
    let remoteIP: String
    let remotePort: Int
    var remoteHostname: String?
    let state: String // ESTABLISHED, SYN_SENT, etc.
    let bytesOut: UInt64
    let bytesIn: UInt64
    let signatureStatus: CodeSignatureStatus
    let threatScore: Int
    let threatLevel: ThreatLevel
    let threatReasons: [ThreatReason]
    let beaconCount: Int
    let lastSeen: Date

    var formattedBytesOut: String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesOut), countStyle: .binary)
    }

    var formattedBytesIn: String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesIn), countStyle: .binary)
    }

    var remoteDisplay: String {
        if let host = remoteHostname, !host.isEmpty, host != remoteIP {
            return "\(host) (\(remoteIP):\(remotePort))"
        }
        return "\(remoteIP):\(remotePort)"
    }
}

struct PublicIPInfo: Equatable {
    let ip: String
    let city: String
    let region: String
    let country: String
    let org: String

    var locationSummary: String {
        [city, region, country].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct VPNInterfaceInfo: Identifiable, Equatable {
    let id: String // interface name e.g. utun3
    let name: String
    let address: String
}

enum LogSeverity: String, CaseIterable, Codable {
    case info = "Info"
    case warning = "Warning"
    case alert = "Alert"

    var color: Color {
        switch self {
        case .info: return .blue
        case .warning: return .orange
        case .alert: return .red
        }
    }

    var icon: String {
        switch self {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .alert: return "shield.slash.fill"
        }
    }
}

struct SecurityLogEntry: Identifiable, Codable {
    let id: UUID
    let timestamp: Date
    let severity: LogSeverity
    let category: String
    let message: String

    init(id: UUID = UUID(), timestamp: Date = Date(), severity: LogSeverity, category: String, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.severity = severity
        self.category = category
        self.message = message
    }
}

enum AppTab: String, CaseIterable, Identifiable {
    case killSwitch = "Kill Switch"
    case threatMonitor = "Threat Monitor"
    case rules = "Rules & Blocklist"
    case tools = "Pro Tools"
    case logs = "Security Logs"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .killSwitch: return "shield.lefthalf.filled"
        case .threatMonitor: return "radar"
        case .rules: return "list.bullet.rectangle.portrait"
        case .tools: return "wrench.and.screwdriver.fill"
        case .logs: return "doc.text.magnifyingglass"
        }
    }
}

// MARK: - World Clock & Weather Models

enum WeatherCountry: String, CaseIterable, Identifiable, Codable {
    case iran = "Iran"
    case canada = "Canada"

    var id: String { rawValue }

    var flag: String {
        switch self {
        case .iran: return "🇮🇷"
        case .canada: return "🇨🇦"
        }
    }
}

struct WeatherCity: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let country: WeatherCountry
    let latitude: Double
    let longitude: Double
    let timeZoneIdentifier: String
    var isCustom: Bool = false

    var timeZone: TimeZone {
        TimeZone(identifier: timeZoneIdentifier) ?? .current
    }

    static let iranCities: [WeatherCity] = [
        WeatherCity(id: "tehran", name: "Tehran", country: .iran, latitude: 35.6892, longitude: 51.3890, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "mashhad", name: "Mashhad", country: .iran, latitude: 36.2605, longitude: 59.6168, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "isfahan", name: "Isfahan", country: .iran, latitude: 32.6546, longitude: 51.6680, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "shiraz", name: "Shiraz", country: .iran, latitude: 29.5918, longitude: 52.5837, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "tabriz", name: "Tabriz", country: .iran, latitude: 38.0962, longitude: 46.2738, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "karaj", name: "Karaj", country: .iran, latitude: 35.8400, longitude: 50.9391, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "ahvaz", name: "Ahvaz", country: .iran, latitude: 31.3183, longitude: 48.6706, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "qom", name: "Qom", country: .iran, latitude: 34.6416, longitude: 50.8746, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "rasht", name: "Rasht", country: .iran, latitude: 37.2808, longitude: 49.5832, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "yazd", name: "Yazd", country: .iran, latitude: 31.8974, longitude: 54.3569, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "kerman", name: "Kerman", country: .iran, latitude: 30.2839, longitude: 57.0834, timeZoneIdentifier: "Asia/Tehran"),
        WeatherCity(id: "kish", name: "Kish", country: .iran, latitude: 26.5578, longitude: 53.9801, timeZoneIdentifier: "Asia/Tehran")
    ]

    static let canadaCities: [WeatherCity] = [
        WeatherCity(id: "toronto", name: "Toronto", country: .canada, latitude: 43.6532, longitude: -79.3832, timeZoneIdentifier: "America/Toronto"),
        WeatherCity(id: "vancouver", name: "Vancouver", country: .canada, latitude: 49.2827, longitude: -123.1207, timeZoneIdentifier: "America/Vancouver"),
        WeatherCity(id: "montreal", name: "Montreal", country: .canada, latitude: 45.5017, longitude: -73.5673, timeZoneIdentifier: "America/Toronto"),
        WeatherCity(id: "calgary", name: "Calgary", country: .canada, latitude: 51.0447, longitude: -114.0719, timeZoneIdentifier: "America/Edmonton"),
        WeatherCity(id: "edmonton", name: "Edmonton", country: .canada, latitude: 53.5461, longitude: -113.4938, timeZoneIdentifier: "America/Edmonton"),
        WeatherCity(id: "ottawa", name: "Ottawa", country: .canada, latitude: 45.4215, longitude: -75.6972, timeZoneIdentifier: "America/Toronto"),
        WeatherCity(id: "winnipeg", name: "Winnipeg", country: .canada, latitude: 49.8951, longitude: -97.1384, timeZoneIdentifier: "America/Winnipeg"),
        WeatherCity(id: "halifax", name: "Halifax", country: .canada, latitude: 44.6488, longitude: -63.5752, timeZoneIdentifier: "America/Halifax"),
        WeatherCity(id: "quebec_city", name: "Quebec City", country: .canada, latitude: 46.8139, longitude: -71.2080, timeZoneIdentifier: "America/Toronto"),
        WeatherCity(id: "victoria", name: "Victoria", country: .canada, latitude: 48.4284, longitude: -123.3656, timeZoneIdentifier: "America/Vancouver"),
        WeatherCity(id: "st_johns", name: "St. John's", country: .canada, latitude: 47.5615, longitude: -52.7126, timeZoneIdentifier: "America/St_Johns"),
        WeatherCity(id: "saskatoon", name: "Saskatoon", country: .canada, latitude: 52.1332, longitude: -106.6700, timeZoneIdentifier: "America/Regina")
    ]

    static func iranCity(id: String, custom: [WeatherCity] = []) -> WeatherCity {
        (iranCities + custom.filter { $0.country == .iran }).first(where: { $0.id == id }) ?? iranCities[0]
    }

    static func canadaCity(id: String, custom: [WeatherCity] = []) -> WeatherCity {
        (canadaCities + custom.filter { $0.country == .canada }).first(where: { $0.id == id }) ?? canadaCities[0]
    }
}

struct GeocodingCityResult: Identifiable, Hashable {
    let id: String
    let name: String
    let admin1: String
    let countryName: String
    let countryCode: String
    let latitude: Double
    let longitude: Double
    let timeZoneIdentifier: String

    var subtitle: String {
        [admin1, countryName].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct DailyForecastItem: Identifiable, Equatable {
    let id: String // ISO date yyyy-MM-dd
    let date: Date
    let weatherCode: Int
    let minTempC: Double
    let maxTempC: Double

    var sfSymbol: String {
        CityWeatherInfo.symbol(for: weatherCode, isDay: true)
    }

    var symbolColor: Color {
        CityWeatherInfo.color(for: weatherCode, isDay: true)
    }
}

struct CityWeatherInfo: Equatable {
    let cityID: String
    let temperatureC: Double
    let apparentTemperatureC: Double
    let humidityPercent: Int
    let windSpeedKmh: Double
    let weatherCode: Int
    let isDay: Bool
    let fetchedAt: Date
    let forecast: [DailyForecastItem]

    var formattedTemperature: String {
        "\(Int(temperatureC.rounded()))°C"
    }

    var formattedFeelsLike: String {
        "\(Int(apparentTemperatureC.rounded()))°C"
    }

    var formattedWind: String {
        "\(Int(windSpeedKmh.rounded())) km/h"
    }

    var conditionDescription: String {
        L10n.weatherCondition(code: weatherCode, isDay: isDay, lang: .english)
    }

    func conditionDescription(lang: AppLanguage) -> String {
        L10n.weatherCondition(code: weatherCode, isDay: isDay, lang: lang)
    }

    var sfSymbol: String {
        Self.symbol(for: weatherCode, isDay: isDay)
    }

    var symbolColor: Color {
        Self.color(for: weatherCode, isDay: isDay)
    }

    static func symbol(for weatherCode: Int, isDay: Bool) -> String {
        switch weatherCode {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 65, 66, 67: return "cloud.rain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 80, 81, 82: return "cloud.heavyrain.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func color(for weatherCode: Int, isDay: Bool) -> Color {
        switch weatherCode {
        case 0: return isDay ? .orange : .indigo
        case 1, 2: return isDay ? .yellow : .indigo
        case 3, 45, 48: return .gray
        case 51...67, 80...82: return .blue
        case 71...77, 85, 86: return .cyan
        case 95, 96, 99: return .purple
        default: return .secondary
        }
    }
}

// MARK: - Live Currency, Speed/Ping & Leak Check Models

struct CurrencyRatesInfo: Equatable {
    let usdToCad: Double
    let cadToUsd: Double
    let usdToToman: Double?
    let cadToToman: Double?
    let btcUsd: Double?
    let fetchedAt: Date
}

struct NetworkSpeedSample: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let downloadBytesPerSec: Double
    let uploadBytesPerSec: Double
}

struct LeakCheckReport: Equatable {
    let dnsServers: [String]
    let localGlobalIPv6Addresses: [String]
    let publicIPv6Address: String?
    let checkedAt: Date

    var hasIPv6Exposure: Bool {
        publicIPv6Address != nil || !localGlobalIPv6Addresses.isEmpty
    }

    var hasLocalDNS: Bool {
        dnsServers.contains { ip in
            ip.hasPrefix("192.168.") || ip.hasPrefix("10.") || ip.hasPrefix("172.16.") || ip.hasPrefix("172.17.")
        }
    }
}

// MARK: - Pro Tools & System Health Models

enum DNSPreset: String, CaseIterable, Identifiable, Codable {
    case dhcp = "dhcp"
    case cloudflare = "cloudflare"
    case quad9 = "quad9"
    case adguard = "adguard"
    case google = "google"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .dhcp: return "Automatic (DHCP)"
        case .cloudflare: return "Cloudflare (1.1.1.1)"
        case .quad9: return "Quad9 Security (9.9.9.9)"
        case .adguard: return "AdGuard AdBlock (94.140.14.14)"
        case .google: return "Google (8.8.8.8)"
        }
    }

    var servers: [String] {
        switch self {
        case .dhcp: return ["Empty"]
        case .cloudflare: return ["1.1.1.1", "1.0.0.1"]
        case .quad9: return ["9.9.9.9", "149.112.112.112"]
        case .adguard: return ["94.140.14.14", "94.140.15.15"]
        case .google: return ["8.8.8.8", "8.8.4.4"]
        }
    }
}

struct SystemHealthInfo: Equatable {
    let cpuUsagePercent: Double
    let memoryUsedGB: Double
    let memoryTotalGB: Double
    let batteryPercent: Int?
    let isCharging: Bool

    var memoryPercent: Double {
        guard memoryTotalGB > 0 else { return 0 }
        return min(100, (memoryUsedGB / memoryTotalGB) * 100.0)
    }
}

struct PingTargetResult: Identifiable, Equatable {
    let id: String
    let name: String
    let host: String
    let latencyMs: Double?
    let isReachable: Bool
    let checkedAt: Date
    let isCustom: Bool
}

struct AppBandwidthSummary: Identifiable, Equatable {
    let id: String
    let processName: String
    let pid: Int32
    let bytesOut: UInt64
    let bytesIn: UInt64
    let executablePath: String

    var totalBytes: UInt64 { bytesOut + bytesIn }

    var formattedTotal: String {
        ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .binary)
    }

    var formattedOut: String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesOut), countStyle: .binary)
    }

    var formattedIn: String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesIn), countStyle: .binary)
    }
}

struct IPKillSwitchBackupConfig: Codable {
    var version: Int = 1
    var exportedAt: Date = Date()
    var autoProtectEnabled: Bool
    var requireActiveVPN: Bool
    var allowLAN: Bool
    var blockIPv6: Bool
    var trustedPublicIP: String
    var allowedVPNEndpointIP: String
    var blockedIPs: [String]
    var trustedProcesses: [String]
    var threatFeedIPs: [String]
    var selectedIranCityID: String
    var selectedCanadaCityID: String
    var customCities: [WeatherCity]
    var language: String
    var menuBarDisplayMode: String
    var notificationsEnabled: Bool
    var globalHotkeyEnabled: Bool
    var trustedWiFiSSIDs: [String]
    var untrustedWiFiGuardEnabled: Bool
    var untrustedWiFiAutoKillSwitch: Bool
    var autoQuitAppsEnabled: Bool
    var autoQuitAppNames: [String]
    var customPingHosts: [String]
}
