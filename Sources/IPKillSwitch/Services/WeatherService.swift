import Foundation

enum WeatherService {
    private struct OpenMeteoResponse: Decodable {
        let current: CurrentWeather
        let daily: DailyForecast?

        struct CurrentWeather: Decodable {
            let temperature_2m: Double
            let relative_humidity_2m: Int
            let apparent_temperature: Double
            let is_day: Int
            let weather_code: Int
            let wind_speed_10m: Double
        }

        struct DailyForecast: Decodable {
            let time: [String]
            let weather_code: [Int]
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
        }
    }

    private struct GeocodingResponse: Decodable {
        let results: [GeocodingItem]?

        struct GeocodingItem: Decodable {
            let id: Int
            let name: String
            let latitude: Double
            let longitude: Double
            let country_code: String?
            let country: String?
            let admin1: String?
            let timezone: String?
        }
    }

    static func fetchWeather(for city: WeatherCity) async -> CityWeatherInfo? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", city.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", city.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "forecast_days", value: "5"),
            URLQueryItem(name: "timezone", value: "auto")
        ]

        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 6.0
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }
            let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
            let c = decoded.current

            var forecastItems: [DailyForecastItem] = []
            if let daily = decoded.daily {
                let df = DateFormatter()
                df.dateFormat = "yyyy-MM-dd"
                df.timeZone = city.timeZone
                let count = min(
                    daily.time.count,
                    min(daily.weather_code.count, min(daily.temperature_2m_min.count, daily.temperature_2m_max.count))
                )
                for idx in 0..<count {
                    let dateStr = daily.time[idx]
                    let parsedDate = df.date(from: dateStr) ?? Date().addingTimeInterval(Double(idx) * 86400)
                    forecastItems.append(DailyForecastItem(
                        id: dateStr,
                        date: parsedDate,
                        weatherCode: daily.weather_code[idx],
                        minTempC: daily.temperature_2m_min[idx],
                        maxTempC: daily.temperature_2m_max[idx]
                    ))
                }
            }

            return CityWeatherInfo(
                cityID: city.id,
                temperatureC: c.temperature_2m,
                apparentTemperatureC: c.apparent_temperature,
                humidityPercent: c.relative_humidity_2m,
                windSpeedKmh: c.wind_speed_10m,
                weatherCode: c.weather_code,
                isDay: c.is_day == 1,
                fetchedAt: Date(),
                forecast: forecastItems
            )
        } catch {
            return nil
        }
    }

    static func searchCities(query: String) async -> [GeocodingCityResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }

        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        components?.queryItems = [
            URLQueryItem(name: "name", value: trimmed),
            URLQueryItem(name: "count", value: "10"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json")
        ]

        guard let url = components?.url else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 5.0
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return []
            }
            let decoded = try JSONDecoder().decode(GeocodingResponse.self, from: data)
            return (decoded.results ?? []).map { item in
                GeocodingCityResult(
                    id: "custom_\(item.id)",
                    name: item.name,
                    admin1: item.admin1 ?? "",
                    countryName: item.country ?? "",
                    countryCode: item.country_code ?? "",
                    latitude: item.latitude,
                    longitude: item.longitude,
                    timeZoneIdentifier: item.timezone ?? TimeZone.current.identifier
                )
            }
        } catch {
            return []
        }
    }
}
