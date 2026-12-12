import Foundation

actor GeoIPService {
    private var cache: [String: GeoIPInfo] = [:]
    private var inFlight: Set<String> = []
    private var failedIPs: Set<String> = []

    func cachedInfo(for ip: String) -> GeoIPInfo? {
        cache[ip]
    }

    /// Returns cached GeoIP immediately, or schedules an asynchronous non-blocking lookup.
    func getCachedOrFetchAsync(ip: String) -> GeoIPInfo? {
        if let cached = cache[ip] {
            return cached
        }
        if ThreatAnalyzer.isPrivateOrLocalIP(ip) || failedIPs.contains(ip) || inFlight.contains(ip) {
            return nil
        }

        // Limit concurrent lookups to stay friendly with free GeoIP rate limits
        if inFlight.count >= 4 {
            return nil
        }

        inFlight.insert(ip)
        Task.detached(priority: .utility) { [weak self] in
            let info = await Self.fetchGeoIP(ip: ip)
            await self?.storeResult(ip: ip, info: info)
        }
        return nil
    }

    private func storeResult(ip: String, info: GeoIPInfo?) {
        inFlight.remove(ip)
        if let info {
            cache[ip] = info
        } else {
            failedIPs.insert(ip)
        }
    }

    private static func fetchGeoIP(ip: String) async -> GeoIPInfo? {
        // Primary: ip-api.com (fast, includes countryCode, city, isp, org, as)
        if let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let url = URL(string: "http://ip-api.com/json/\(encoded)?fields=status,country,countryCode,city,isp,org,as") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 4.0
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (json["status"] as? String) == "success" {
                return GeoIPInfo(
                    ip: ip,
                    country: json["country"] as? String ?? "",
                    countryCode: json["countryCode"] as? String ?? "",
                    city: json["city"] as? String ?? "",
                    isp: json["isp"] as? String ?? "",
                    org: json["org"] as? String ?? "",
                    asn: json["as"] as? String ?? ""
                )
            }
        }

        // Fallback: ipinfo.io
        if let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let url = URL(string: "https://ipinfo.io/\(encoded)/json") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 4.0
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let cc = json["country"] as? String {
                let org = json["org"] as? String ?? ""
                return GeoIPInfo(
                    ip: ip,
                    country: cc,
                    countryCode: cc,
                    city: json["city"] as? String ?? "",
                    isp: org,
                    org: org,
                    asn: org.components(separatedBy: " ").first ?? ""
                )
            }
        }
        return nil
    }
}
