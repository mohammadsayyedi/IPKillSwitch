import Foundation

enum SiteCategory: String, Codable, CaseIterable, Identifiable, Hashable {
    case iranian
    case global
    case custom

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.iranian, .persian): return "ایرانی"
        case (.iranian, .english): return "Iranian"
        case (.global, .persian): return "بین‌المللی"
        case (.global, .english): return "Global"
        case (.custom, .persian): return "سفارشی"
        case (.custom, .english): return "Custom"
        }
    }
}

struct PingSiteTarget: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var urlString: String
    var category: SiteCategory

    var displayHost: String {
        if let host = URL(string: urlString)?.host {
            return host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        }
        return urlString
    }

    static let defaults: [PingSiteTarget] = [
        // Iranian sites (commonly geo-blocked on foreign IPs)
        PingSiteTarget(name: "دیجی‌کالا (Digikala)", urlString: "https://www.digikala.com", category: .iranian),
        PingSiteTarget(name: "اسنپ (Snapp)", urlString: "https://snapp.ir", category: .iranian),
        PingSiteTarget(name: "دیوار (Divar)", urlString: "https://divar.ir", category: .iranian),
        PingSiteTarget(name: "ترب (Torob)", urlString: "https://torob.com", category: .iranian),
        PingSiteTarget(name: "آپارات (Aparat)", urlString: "https://www.aparat.com", category: .iranian),
        PingSiteTarget(name: "شاپرک (Shaparak)", urlString: "https://shaparak.ir", category: .iranian),
        PingSiteTarget(name: "بانک ملت (Bank Mellat)", urlString: "https://www.bankmellat.ir", category: .iranian),

        // Global sites (commonly filtered on Iranian IPs)
        PingSiteTarget(name: "Google", urlString: "https://www.google.com", category: .global),
        PingSiteTarget(name: "GitHub", urlString: "https://github.com", category: .global),
        PingSiteTarget(name: "Telegram", urlString: "https://telegram.org", category: .global),
        PingSiteTarget(name: "YouTube", urlString: "https://www.youtube.com", category: .global),
        PingSiteTarget(name: "ChatGPT", urlString: "https://chatgpt.com", category: .global)
    ]
}

enum SitePingStatus: Equatable {
    case idle
    case checking
    case reachable(statusCode: Int, latencyMs: Int)
    case blocked(statusCode: Int, latencyMs: Int, reason: String)
    case unreachable(reason: String)

    var isReachable: Bool {
        if case .reachable = self { return true }
        return false
    }

    var isBlocked: Bool {
        if case .blocked = self { return true }
        return false
    }

    var isUnreachable: Bool {
        if case .unreachable = self { return true }
        return false
    }

    var latencyMs: Int? {
        switch self {
        case .reachable(_, let ms), .blocked(_, let ms, _):
            return ms
        default:
            return nil
        }
    }
}

struct SitePingResult: Identifiable, Equatable {
    var id: UUID
    var status: SitePingStatus
    var checkedAt: Date?
    var checkedWithIP: String?
}

final class SitePingMonitor {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6.0
        config.timeoutIntervalForResource = 8.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "fa-IR,fa;q=0.9,en-US;q=0.8,en;q=0.7"
        ]
        self.session = URLSession(configuration: config)
    }

    func checkSite(_ site: PingSiteTarget, currentIP: String) async -> SitePingResult {
        guard let url = normalizedURL(from: site.urlString) else {
            return SitePingResult(
                id: site.id,
                status: .unreachable(reason: "Invalid URL"),
                checkedAt: Date(),
                checkedWithIP: currentIP
            )
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("bytes=0-2048", forHTTPHeaderField: "Range")

        let start = CFAbsoluteTimeGetCurrent()
        do {
            let (data, response) = try await session.data(for: request)
            let elapsedMs = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000.0))

            guard let http = response as? HTTPURLResponse else {
                return SitePingResult(
                    id: site.id,
                    status: .unreachable(reason: "No HTTP response"),
                    checkedAt: Date(),
                    checkedWithIP: currentIP
                )
            }

            let code = http.statusCode
            let bodyPrefix = String(data: data.prefix(2048), encoding: .utf8)?.lowercased() ?? ""

            // Geo-block / WAF / Access Denied detection
            if code == 403 || code == 451 || code == 429 {
                let reason = code == 451 ? "Geo-Blocked (451)" : (code == 403 ? "Forbidden / Geo-Blocked (403)" : "Rate Limited (429)")
                return SitePingResult(
                    id: site.id,
                    status: .blocked(statusCode: code, latencyMs: elapsedMs, reason: reason),
                    checkedAt: Date(),
                    checkedWithIP: currentIP
                )
            }

            if code >= 500 {
                return SitePingResult(
                    id: site.id,
                    status: .blocked(statusCode: code, latencyMs: elapsedMs, reason: "Server/WAF Error (\(code))"),
                    checkedAt: Date(),
                    checkedWithIP: currentIP
                )
            }

            if bodyPrefix.contains("access denied") ||
               bodyPrefix.contains("not available in your country") ||
               bodyPrefix.contains("دسترسی شما") && bodyPrefix.contains("محدود") {
                return SitePingResult(
                    id: site.id,
                    status: .blocked(statusCode: code, latencyMs: elapsedMs, reason: "Geo-Restricted Page"),
                    checkedAt: Date(),
                    checkedWithIP: currentIP
                )
            }

            return SitePingResult(
                id: site.id,
                status: .reachable(statusCode: code, latencyMs: elapsedMs),
                checkedAt: Date(),
                checkedWithIP: currentIP
            )
        } catch let err as URLError {
            let reason: String
            switch err.code {
            case .timedOut:
                reason = "Timeout"
            case .cannotFindHost, .dnsLookupFailed:
                reason = "DNS Error"
            case .cannotConnectToHost:
                reason = "Connection Refused"
            case .networkConnectionLost:
                reason = "Connection Reset"
            case .secureConnectionFailed, .serverCertificateUntrusted:
                reason = "TLS/SSL Blocked"
            case .notConnectedToInternet:
                reason = "Offline"
            default:
                reason = err.localizedDescription
            }
            return SitePingResult(
                id: site.id,
                status: .unreachable(reason: reason),
                checkedAt: Date(),
                checkedWithIP: currentIP
            )
        } catch {
            return SitePingResult(
                id: site.id,
                status: .unreachable(reason: error.localizedDescription),
                checkedAt: Date(),
                checkedWithIP: currentIP
            )
        }
    }

    private func normalizedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }
        return URL(string: "https://\(trimmed)")
    }
}
