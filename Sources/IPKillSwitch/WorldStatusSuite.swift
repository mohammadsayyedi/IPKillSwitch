import Foundation
import SwiftUI

// MARK: - Models

enum WorldCountry: String, CaseIterable, Identifiable, Codable {
    case iran = "Iran"
    case canada = "Canada"

    var id: String { rawValue }

    var flag: String {
        switch self {
        case .iran: return "🇮🇷"
        case .canada: return "🇨🇦"
        }
    }

    func displayName(l10n: L10n) -> String {
        switch self {
        case .iran: return l10n.t("ایران", "Iran")
        case .canada: return l10n.t("کانادا", "Canada")
        }
    }
}

struct SelectableCity: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let country: WorldCountry
    let latitude: Double
    let longitude: Double
    let timeZoneIdentifier: String
    var isCustom: Bool = false

    var timeZone: TimeZone {
        TimeZone(identifier: timeZoneIdentifier) ?? .current
    }

    static let iranCities: [SelectableCity] = [
        SelectableCity(id: "tehran", name: "Tehran", country: .iran, latitude: 35.6892, longitude: 51.3890, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "mashhad", name: "Mashhad", country: .iran, latitude: 36.2605, longitude: 59.6168, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "isfahan", name: "Isfahan", country: .iran, latitude: 32.6546, longitude: 51.6680, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "shiraz", name: "Shiraz", country: .iran, latitude: 29.5918, longitude: 52.5837, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "tabriz", name: "Tabriz", country: .iran, latitude: 38.0962, longitude: 46.2738, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "karaj", name: "Karaj", country: .iran, latitude: 35.8400, longitude: 50.9391, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "ahvaz", name: "Ahvaz", country: .iran, latitude: 31.3183, longitude: 48.6706, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "qom", name: "Qom", country: .iran, latitude: 34.6416, longitude: 50.8746, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "rasht", name: "Rasht", country: .iran, latitude: 37.2808, longitude: 49.5832, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "yazd", name: "Yazd", country: .iran, latitude: 31.8974, longitude: 54.3569, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "kerman", name: "Kerman", country: .iran, latitude: 30.2839, longitude: 57.0834, timeZoneIdentifier: "Asia/Tehran"),
        SelectableCity(id: "kish", name: "Kish", country: .iran, latitude: 26.5578, longitude: 53.9801, timeZoneIdentifier: "Asia/Tehran")
    ]

    static let canadaCities: [SelectableCity] = [
        SelectableCity(id: "toronto", name: "Toronto", country: .canada, latitude: 43.6532, longitude: -79.3832, timeZoneIdentifier: "America/Toronto"),
        SelectableCity(id: "vancouver", name: "Vancouver", country: .canada, latitude: 49.2827, longitude: -123.1207, timeZoneIdentifier: "America/Vancouver"),
        SelectableCity(id: "montreal", name: "Montreal", country: .canada, latitude: 45.5017, longitude: -73.5673, timeZoneIdentifier: "America/Toronto"),
        SelectableCity(id: "calgary", name: "Calgary", country: .canada, latitude: 51.0447, longitude: -114.0719, timeZoneIdentifier: "America/Edmonton"),
        SelectableCity(id: "edmonton", name: "Edmonton", country: .canada, latitude: 53.5461, longitude: -113.4938, timeZoneIdentifier: "America/Edmonton"),
        SelectableCity(id: "ottawa", name: "Ottawa", country: .canada, latitude: 45.4215, longitude: -75.6972, timeZoneIdentifier: "America/Toronto"),
        SelectableCity(id: "winnipeg", name: "Winnipeg", country: .canada, latitude: 49.8951, longitude: -97.1384, timeZoneIdentifier: "America/Winnipeg"),
        SelectableCity(id: "halifax", name: "Halifax", country: .canada, latitude: 44.6488, longitude: -63.5752, timeZoneIdentifier: "America/Halifax"),
        SelectableCity(id: "quebec_city", name: "Quebec City", country: .canada, latitude: 46.8139, longitude: -71.2080, timeZoneIdentifier: "America/Toronto"),
        SelectableCity(id: "victoria", name: "Victoria", country: .canada, latitude: 48.4284, longitude: -123.3656, timeZoneIdentifier: "America/Vancouver"),
        SelectableCity(id: "st_johns", name: "St. John's", country: .canada, latitude: 47.5615, longitude: -52.7126, timeZoneIdentifier: "America/St_Johns"),
        SelectableCity(id: "saskatoon", name: "Saskatoon", country: .canada, latitude: 52.1332, longitude: -106.6700, timeZoneIdentifier: "America/Regina")
    ]
}

struct WorldGeocodingResult: Identifiable, Hashable {
    let id: String
    let name: String
    let admin1: String
    let countryName: String
    let latitude: Double
    let longitude: Double
    let timeZoneIdentifier: String

    var subtitle: String {
        [admin1, countryName].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct WorldForecastDay: Identifiable, Equatable {
    let id: String
    let date: Date
    let weatherCode: Int
    let minTempC: Double
    let maxTempC: Double

    var sfSymbol: String { WorldWeatherSnapshot.symbol(for: weatherCode, isDay: true) }
    var symbolColor: Color { WorldWeatherSnapshot.color(for: weatherCode, isDay: true) }
}

struct WorldWeatherSnapshot: Equatable {
    let cityID: String
    let temperatureC: Double
    let apparentTemperatureC: Double
    let humidityPercent: Int
    let windSpeedKmh: Double
    let weatherCode: Int
    let isDay: Bool
    let fetchedAt: Date
    let forecast: [WorldForecastDay]

    var formattedTemp: String { "\(Int(temperatureC.rounded()))°C" }
    var formattedFeelsLike: String { "\(Int(apparentTemperatureC.rounded()))°C" }
    var formattedWind: String { "\(Int(windSpeedKmh.rounded())) km/h" }
    var sfSymbol: String { Self.symbol(for: weatherCode, isDay: isDay) }
    var symbolColor: Color { Self.color(for: weatherCode, isDay: isDay) }

    func conditionText(l10n: L10n) -> String {
        switch weatherCode {
        case 0: return isDay ? l10n.t("آسمان صاف", "Clear Sky") : l10n.t("شب صاف", "Clear Night")
        case 1: return l10n.t("عمدتاً صاف", "Mainly Clear")
        case 2: return l10n.t("نیمه‌ابری", "Partly Cloudy")
        case 3: return l10n.t("ابری", "Overcast")
        case 45, 48: return l10n.t("مه‌آلود", "Foggy")
        case 51, 53, 55: return l10n.t("نم‌نم باران", "Drizzle")
        case 56, 57: return l10n.t("باران یخ‌زده", "Freezing Drizzle")
        case 61: return l10n.t("باران سبک", "Light Rain")
        case 63: return l10n.t("باران متوسط", "Moderate Rain")
        case 65: return l10n.t("باران شدید", "Heavy Rain")
        case 66, 67: return l10n.t("باران منجمد", "Freezing Rain")
        case 71: return l10n.t("برف سبک", "Light Snow")
        case 73: return l10n.t("برف متوسط", "Moderate Snow")
        case 75: return l10n.t("برف سنگین", "Heavy Snow")
        case 77: return l10n.t("دانه‌های برف", "Snow Grains")
        case 80, 81, 82: return l10n.t("رگبار باران", "Rain Showers")
        case 85, 86: return l10n.t("رگبار برف", "Snow Showers")
        case 95: return l10n.t("رعد و برق", "Thunderstorm")
        case 96, 99: return l10n.t("طوفان و تگرگ", "Thunderstorm & Hail")
        default: return l10n.t("نامشخص", "Unknown")
        }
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

struct WorldCurrencySnapshot: Equatable {
    let usdToCad: Double
    let cadToUsd: Double
    let usdToToman: Double?
    let cadToToman: Double?
    let btcUsd: Double?
    let fetchedAt: Date
}

enum QuickDNSPreset: String, CaseIterable, Identifiable {
    case dhcp
    case cloudflare
    case quad9
    case adguard
    case google

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dhcp: return "DHCP"
        case .cloudflare: return "Cloudflare"
        case .quad9: return "Quad9"
        case .adguard: return "AdGuard"
        case .google: return "Google"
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

// MARK: - World Status Controller

@MainActor
final class WorldStatusController: ObservableObject {
    @Published var customCities: [SelectableCity] = [] {
        didSet { saveCustomCities() }
    }
    @Published var selectedIranCityID: String = "tehran" {
        didSet {
            UserDefaults.standard.set(selectedIranCityID, forKey: "v3_selectedIranCityID")
            if isInitialized && oldValue != selectedIranCityID {
                Task { await refreshWeather(for: .iran) }
            }
        }
    }
    @Published var selectedCanadaCityID: String = "toronto" {
        didSet {
            UserDefaults.standard.set(selectedCanadaCityID, forKey: "v3_selectedCanadaCityID")
            if isInitialized && oldValue != selectedCanadaCityID {
                Task { await refreshWeather(for: .canada) }
            }
        }
    }

    @Published var iranWeather: WorldWeatherSnapshot? = nil
    @Published var canadaWeather: WorldWeatherSnapshot? = nil
    @Published var isLoadingIran: Bool = false
    @Published var isLoadingCanada: Bool = false
    @Published var iranError: String? = nil
    @Published var canadaError: String? = nil
    @Published var lastWeatherUpdate: Date? = nil

    @Published var currency: WorldCurrencySnapshot? = nil
    @Published var isLoadingCurrency: Bool = false
    @Published var currencyError: String? = nil

    @Published var activeDNSPreset: QuickDNSPreset = .dhcp
    @Published var isApplyingDNS: Bool = false
    @Published var lastDNSMessage: String? = nil

    private var isInitialized = false
    private var refreshTimer: Timer?

    var availableIranCities: [SelectableCity] {
        SelectableCity.iranCities + customCities.filter { $0.country == .iran }
    }

    var availableCanadaCities: [SelectableCity] {
        SelectableCity.canadaCities + customCities.filter { $0.country == .canada }
    }

    var selectedIranCity: SelectableCity {
        availableIranCities.first(where: { $0.id == selectedIranCityID }) ?? SelectableCity.iranCities[0]
    }

    var selectedCanadaCity: SelectableCity {
        availableCanadaCities.first(where: { $0.id == selectedCanadaCityID }) ?? SelectableCity.canadaCities[0]
    }

    var isLoadingWeather: Bool { isLoadingIran || isLoadingCanada }

    init() {
        loadPersisted()
        isInitialized = true
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 900.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshAll()
            }
        }
        Task {
            await refreshAll()
        }
    }

    private func loadPersisted() {
        let ud = UserDefaults.standard
        if let data = ud.data(forKey: "v3_customWorldCities"),
           let decoded = try? JSONDecoder().decode([SelectableCity].self, from: data) {
            customCities = decoded
        }
        if let savedIr = ud.string(forKey: "v3_selectedIranCityID"),
           availableIranCities.contains(where: { $0.id == savedIr }) {
            selectedIranCityID = savedIr
        }
        if let savedCa = ud.string(forKey: "v3_selectedCanadaCityID"),
           availableCanadaCities.contains(where: { $0.id == savedCa }) {
            selectedCanadaCityID = savedCa
        }
    }

    private func saveCustomCities() {
        if let data = try? JSONEncoder().encode(customCities) {
            UserDefaults.standard.set(data, forKey: "v3_customWorldCities")
        }
    }

    func refreshAll() async {
        async let w: Void = refreshWeather()
        async let c: Void = refreshCurrency()
        _ = await (w, c)
    }

    func refreshWeather() async {
        async let ir: Void = refreshWeather(for: .iran)
        async let ca: Void = refreshWeather(for: .canada)
        _ = await (ir, ca)
    }

    func refreshWeather(for country: WorldCountry) async {
        switch country {
        case .iran:
            let city = selectedIranCity
            isLoadingIran = true
            iranError = nil
            let snap = await Self.fetchWeather(for: city)
            guard selectedIranCityID == city.id else { isLoadingIran = false; return }
            if let snap = snap {
                iranWeather = snap
                lastWeatherUpdate = Date()
            } else {
                iranError = "Weather unavailable"
            }
            isLoadingIran = false
        case .canada:
            let city = selectedCanadaCity
            isLoadingCanada = true
            canadaError = nil
            let snap = await Self.fetchWeather(for: city)
            guard selectedCanadaCityID == city.id else { isLoadingCanada = false; return }
            if let snap = snap {
                canadaWeather = snap
                lastWeatherUpdate = Date()
            } else {
                canadaError = "Weather unavailable"
            }
            isLoadingCanada = false
        }
    }

    func addCustomCity(from result: WorldGeocodingResult, for country: WorldCountry) {
        let city = SelectableCity(
            id: "\(country.rawValue.lowercased())_\(result.id)",
            name: result.name,
            country: country,
            latitude: result.latitude,
            longitude: result.longitude,
            timeZoneIdentifier: result.timeZoneIdentifier,
            isCustom: true
        )
        if !customCities.contains(where: { $0.id == city.id }) {
            customCities.append(city)
        }
        switch country {
        case .iran: selectedIranCityID = city.id
        case .canada: selectedCanadaCityID = city.id
        }
    }

    func removeCustomCity(id: String) {
        customCities.removeAll { $0.id == id }
        if selectedIranCityID == id { selectedIranCityID = SelectableCity.iranCities[0].id }
        if selectedCanadaCityID == id { selectedCanadaCityID = SelectableCity.canadaCities[0].id }
    }

    func refreshCurrency() async {
        guard !isLoadingCurrency else { return }
        isLoadingCurrency = true
        currencyError = nil
        defer { isLoadingCurrency = false }
        if let rates = await Self.fetchCurrencyRates() {
            currency = rates
        } else {
            currencyError = "Rates unavailable"
        }
    }

    func applyDNSPreset(_ preset: QuickDNSPreset) async {
        guard !isApplyingDNS else { return }
        isApplyingDNS = true
        lastDNSMessage = nil
        defer { isApplyingDNS = false }

        let result = await Self.runDNSSwitch(preset)
        switch result {
        case .success(let msg):
            activeDNSPreset = preset
            lastDNSMessage = msg
        case .failure(let err):
            lastDNSMessage = err.localizedDescription
        }
    }

    func menuBarTimeString(at date: Date = Date()) -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        df.timeZone = selectedIranCity.timeZone
        let ir = df.string(from: date)
        df.timeZone = selectedCanadaCity.timeZone
        let ca = df.string(from: date)
        return "🇮🇷\(ir) 🇨🇦\(ca)"
    }

    func menuBarWeatherString() -> String {
        let irT = iranWeather?.formattedTemp ?? "--"
        let caT = canadaWeather?.formattedTemp ?? "--"
        return "🇮🇷\(irT) 🇨🇦\(caT)"
    }

    // MARK: - Network Fetchers

    private struct OpenMeteoResp: Decodable {
        let current: Current
        let daily: Daily?
        struct Current: Decodable {
            let temperature_2m: Double
            let relative_humidity_2m: Int
            let apparent_temperature: Double
            let is_day: Int
            let weather_code: Int
            let wind_speed_10m: Double
        }
        struct Daily: Decodable {
            let time: [String]
            let weather_code: [Int]
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
        }
    }

    private struct GeocodingResp: Decodable {
        let results: [Item]?
        struct Item: Decodable {
            let id: Int
            let name: String
            let latitude: Double
            let longitude: Double
            let country: String?
            let admin1: String?
            let timezone: String?
        }
    }

    nonisolated static func fetchWeather(for city: SelectableCity) async -> WorldWeatherSnapshot? {
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        comps?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", city.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", city.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "forecast_days", value: "5"),
            URLQueryItem(name: "timezone", value: "auto")
        ]
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6.0
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            let decoded = try JSONDecoder().decode(OpenMeteoResp.self, from: data)
            let c = decoded.current
            var days: [WorldForecastDay] = []
            if let d = decoded.daily {
                let df = DateFormatter()
                df.dateFormat = "yyyy-MM-dd"
                df.timeZone = city.timeZone
                let count = min(d.time.count, min(d.weather_code.count, min(d.temperature_2m_min.count, d.temperature_2m_max.count)))
                for i in 0..<count {
                    let parsed = df.date(from: d.time[i]) ?? Date().addingTimeInterval(Double(i) * 86400)
                    days.append(WorldForecastDay(
                        id: d.time[i],
                        date: parsed,
                        weatherCode: d.weather_code[i],
                        minTempC: d.temperature_2m_min[i],
                        maxTempC: d.temperature_2m_max[i]
                    ))
                }
            }
            return WorldWeatherSnapshot(
                cityID: city.id,
                temperatureC: c.temperature_2m,
                apparentTemperatureC: c.apparent_temperature,
                humidityPercent: c.relative_humidity_2m,
                windSpeedKmh: c.wind_speed_10m,
                weatherCode: c.weather_code,
                isDay: c.is_day == 1,
                fetchedAt: Date(),
                forecast: days
            )
        } catch {
            return nil
        }
    }

    nonisolated static func searchCities(query: String) async -> [WorldGeocodingResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }
        var comps = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        comps?.queryItems = [
            URLQueryItem(name: "name", value: trimmed),
            URLQueryItem(name: "count", value: "10"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5.0
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return [] }
            let decoded = try JSONDecoder().decode(GeocodingResp.self, from: data)
            return (decoded.results ?? []).map { item in
                WorldGeocodingResult(
                    id: "custom_\(item.id)",
                    name: item.name,
                    admin1: item.admin1 ?? "",
                    countryName: item.country ?? "",
                    latitude: item.latitude,
                    longitude: item.longitude,
                    timeZoneIdentifier: item.timezone ?? TimeZone.current.identifier
                )
            }
        } catch {
            return []
        }
    }

    nonisolated static func fetchCurrencyRates() async -> WorldCurrencySnapshot? {
        async let fxTask = fetchUSDFX()
        async let btcTask = fetchBTC()
        async let tomanTask = fetchUSDTToman()
        let fx = await fxTask
        let btc = await btcTask
        let toman = await tomanTask
        guard let usdToCad = fx?.cad, usdToCad > 0 else { return nil }
        let cadToUsd = 1.0 / usdToCad
        let resolvedUsdToman = toman ?? fx?.irr.map { $0 / 10.0 }
        let cadToman = resolvedUsdToman.map { $0 * cadToUsd }
        return WorldCurrencySnapshot(
            usdToCad: usdToCad,
            cadToUsd: cadToUsd,
            usdToToman: resolvedUsdToman,
            cadToToman: cadToman,
            btcUsd: btc,
            fetchedAt: Date()
        )
    }

    nonisolated private static func fetchUSDFX() async -> (cad: Double, irr: Double?)? {
        if let url = URL(string: "https://open.er-api.com/v6/latest/USD") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 5.0
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rates = json["rates"] as? [String: Double],
               let cad = rates["CAD"] {
                return (cad: cad, irr: rates["IRR"])
            }
        }
        return nil
    }

    nonisolated private static func fetchBTC() async -> Double? {
        guard let url = URL(string: "https://api.coinbase.com/v2/prices/BTC-USD/spot") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.5
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let inner = json["data"] as? [String: Any],
           let str = inner["amount"] as? String {
            return Double(str)
        }
        return nil
    }

    nonisolated private static func fetchUSDTToman() async -> Double? {
        guard let url = URL(string: "https://api.tetherland.com/currencies") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.0
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let d = json["data"] as? [String: Any],
           let cur = d["currencies"] as? [String: Any],
           let usdt = cur["USDT"] as? [String: Any] {
            if let p = usdt["price"] as? Double, p > 10_000 { return p }
            if let p = usdt["price"] as? Int, p > 10_000 { return Double(p) }
        }
        return nil
    }

    nonisolated private static func runDNSSwitch(_ preset: QuickDNSPreset) async -> Result<String, Error> {
        await Task.detached(priority: .userInitiated) {
            let serversArg = preset.servers.joined(separator: " ")
            let shellCmd = "/usr/sbin/networksetup -setdnsservers \"Wi-Fi\" \(serversArg) && /usr/bin/dscacheutil -flushcache"
            let escaped = shellCmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
            let errPipe = Pipe()
            proc.standardError = errPipe
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    return .success("DNS → \(preset.title)")
                } else {
                    let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "Cancelled"
                    return .failure(NSError(domain: "IPKillSwitch.DNS", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: errText.trimmingCharacters(in: .whitespacesAndNewlines)]))
                }
            } catch {
                return .failure(error)
            }
        }.value
    }
}
