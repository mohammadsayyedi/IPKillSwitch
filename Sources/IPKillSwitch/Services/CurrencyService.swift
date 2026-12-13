import Foundation

enum CurrencyService {
    /// Fetches live USD/CAD, BTC/USD, and optional USDT/Toman market rate via free public endpoints.
    static func fetchRates() async -> CurrencyRatesInfo? {
        async let fxTask = fetchUSDFX()
        async let btcTask = fetchBTCUSD()
        async let tomanTask = fetchUSDTToToman()

        let fx = await fxTask
        let btc = await btcTask
        let usdToman = await tomanTask

        guard let usdToCad = fx?.cad, usdToCad > 0 else {
            return nil
        }

        let cadToUsd = 1.0 / usdToCad
        let resolvedUsdToman = usdToman ?? (fx?.irr.map { $0 / 10.0 })
        let cadToman = resolvedUsdToman.map { $0 * cadToUsd }

        return CurrencyRatesInfo(
            usdToCad: usdToCad,
            cadToUsd: cadToUsd,
            usdToToman: resolvedUsdToman,
            cadToToman: cadToman,
            btcUsd: btc,
            fetchedAt: Date()
        )
    }

    private static func fetchUSDFX() async -> (cad: Double, irr: Double?)? {
        // Primary: open.er-api.com (no API key required)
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

        // Fallback: Frankfurter (ECB rates)
        if let url = URL(string: "https://api.frankfurter.app/latest?from=USD&to=CAD") {
            var req = URLRequest(url: url)
            req.timeoutInterval = 5.0
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rates = json["rates"] as? [String: Double],
               let cad = rates["CAD"] {
                return (cad: cad, irr: nil)
            }
        }

        return nil
    }

    private static func fetchBTCUSD() async -> Double? {
        guard let url = URL(string: "https://api.coinbase.com/v2/prices/BTC-USD/spot") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.5
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let inner = json["data"] as? [String: Any],
           let amountStr = inner["amount"] as? String {
            return Double(amountStr)
        }
        return nil
    }

    /// Attempts to fetch free-market USDT/Toman rate from public exchange ticker; falls back cleanly to nil.
    private static func fetchUSDTToToman() async -> Double? {
        guard let url = URL(string: "https://api.tetherland.com/currencies") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.0
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let dataObj = json["data"] as? [String: Any],
           let currencies = dataObj["currencies"] as? [String: Any],
           let usdt = currencies["USDT"] as? [String: Any] {
            if let price = usdt["price"] as? Double, price > 10_000 {
                return price
            }
            if let priceInt = usdt["price"] as? Int, priceInt > 10_000 {
                return Double(priceInt)
            }
        }
        return nil
    }
}
