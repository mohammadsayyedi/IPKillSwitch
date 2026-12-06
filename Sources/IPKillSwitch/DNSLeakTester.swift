import Foundation
import Darwin

enum DNSLeakVerdict: Equatable {
    case idle
    case testing
    case safe
    case warning
    case leaking
    case error(String)

    var isLeaking: Bool {
        if case .leaking = self { return true }
        return false
    }
}

struct DNSResolverInfo: Identifiable, Equatable, Hashable {
    var id: String { ip }
    var ip: String
    var countryCode: String
    var countryName: String
    var asn: String
    var org: String

    var flag: String {
        AppInfo.flagEmoji(for: countryCode)
    }
}

struct DNSLeakReport: Equatable {
    var verdict: DNSLeakVerdict = .idle
    var clientIP: String = "—"
    var clientCountryCode: String = ""
    var clientCountryName: String = ""
    var clientOrg: String = ""
    var resolvers: [DNSResolverInfo] = []
    var rawConclusion: String = ""
    var summaryFA: String = ""
    var summaryEN: String = ""
    var checkedAt: Date? = nil
}

final class DNSLeakTester {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8.0
        config.timeoutIntervalForResource = 12.0
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = [
            "User-Agent": "IPKillSwitch-macOS/\(AppInfo.version)"
        ]
        self.session = URLSession(configuration: config)
    }

    func runTest(currentPublicIP: String, currentCountryCode: String) async -> DNSLeakReport {
        let testID = Int.random(in: 1_000_000...9_999_999)

        // 1. Trigger 5 concurrent real system DNS lookups so macOS sends queries through active resolvers
        await withTaskGroup(of: Void.self) { group in
            for idx in 1...5 {
                let host = "\(idx).\(testID).bash.ws"
                group.addTask {
                    Self.resolveHostViaSystemDNS(host)
                }
            }
        }

        // Brief pause so bash.ws records all resolver hits
        try? await Task.sleep(nanoseconds: 350_000_000)

        // 2. Fetch JSON results from bash.ws
        guard let url = URL(string: "https://bash.ws/dnsleak/test/\(testID)?json") else {
            return DNSLeakReport(
                verdict: .error("Invalid test URL"),
                checkedAt: Date()
            )
        }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return DNSLeakReport(
                    verdict: .error("DNS leak API unavailable"),
                    checkedAt: Date()
                )
            }

            guard let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return DNSLeakReport(
                    verdict: .error("Invalid JSON response"),
                    checkedAt: Date()
                )
            }

            var clientIP = currentPublicIP
            var clientCountry = currentCountryCode.uppercased()
            var clientCountryName = ""
            var clientOrg = ""
            var resolvers: [DNSResolverInfo] = []
            var conclusion = ""

            for item in items {
                let type = (item["type"] as? String ?? "").lowercased()
                let ip = item["ip"] as? String ?? ""
                let cc = (item["country"] as? String ?? "").uppercased()
                let cname = item["country_name"] as? String ?? ""
                let asn = item["asn"] as? String ?? ""
                let org = item["org"] as? String ?? ""

                switch type {
                case "ip":
                    if !ip.isEmpty { clientIP = ip }
                    if !cc.isEmpty { clientCountry = cc }
                    clientCountryName = cname
                    clientOrg = org.isEmpty ? asn : org
                case "dns":
                    if !ip.isEmpty && !resolvers.contains(where: { $0.ip == ip }) {
                        resolvers.append(DNSResolverInfo(
                            ip: ip,
                            countryCode: cc,
                            countryName: cname,
                            asn: asn,
                            org: org.isEmpty ? asn : org
                        ))
                    }
                case "conclusion":
                    conclusion = ip
                default:
                    break
                }
            }

            return evaluateReport(
                clientIP: clientIP,
                clientCountry: clientCountry,
                clientCountryName: clientCountryName,
                clientOrg: clientOrg,
                resolvers: resolvers,
                rawConclusion: conclusion
            )
        } catch {
            return DNSLeakReport(
                verdict: .error(error.localizedDescription),
                checkedAt: Date()
            )
        }
    }

    private func evaluateReport(
        clientIP: String,
        clientCountry: String,
        clientCountryName: String,
        clientOrg: String,
        resolvers: [DNSResolverInfo],
        rawConclusion: String
    ) -> DNSLeakReport {
        var report = DNSLeakReport(
            verdict: .safe,
            clientIP: clientIP,
            clientCountryCode: clientCountry,
            clientCountryName: clientCountryName,
            clientOrg: clientOrg,
            resolvers: resolvers,
            rawConclusion: rawConclusion,
            checkedAt: Date()
        )

        if resolvers.isEmpty {
            report.verdict = .warning
            report.summaryFA = "هیچ سرور DNS خروجی ثبت نشد (ممکن است DoH/فایروال یا تایم‌اوت باشد)."
            report.summaryEN = "No external DNS resolver detected (may be blocked or using DoH)."
            return report
        }

        let resolverCountries = Set(resolvers.map { $0.countryCode }.filter { !$0.isEmpty })
        let lowerConclusion = rawConclusion.lowercased()

        // Critical leak: VPN/Public IP is outside Iran, yet an Iranian DNS resolver responded
        let hasIranDNSWhileForeignIP = !clientCountry.isEmpty && clientCountry != "IR" && resolverCountries.contains("IR")

        // Mismatch: DNS resolvers are in a different country than the public IP
        let countryMismatch = !clientCountry.isEmpty && !resolverCountries.isEmpty && !resolverCountries.contains(clientCountry)

        let apiSaysLeaking = lowerConclusion.contains("is leaking") && !lowerConclusion.contains("not leaking")
        let apiSaysMayLeak = lowerConclusion.contains("may be leaking")

        if hasIranDNSWhileForeignIP {
            report.verdict = .leaking
            report.summaryFA = "نشتی قطعی DNS! IP شما خارج از ایران (\(clientCountry)) است ولی DNS از ایران (🇮🇷) حل می‌شود."
            report.summaryEN = "Confirmed DNS Leak! Your IP is in \(clientCountry) but DNS queries leak through Iran (IR)."
        } else if apiSaysLeaking {
            report.verdict = .leaking
            report.summaryFA = "نشتی DNS شناسایی شد (\(resolvers.count) سرور در \(resolverCountries.joined(separator: ", ")))."
            report.summaryEN = "DNS leak detected (\(resolvers.count) resolvers in \(resolverCountries.joined(separator: ", ")))."
        } else if countryMismatch || apiSaysMayLeak {
            report.verdict = .warning
            let countriesStr = resolverCountries.sorted().joined(separator: ", ")
            report.summaryFA = "احتمال نشتی DNS: کشور IP شما (\(clientCountry)) با کشور DNS (\(countriesStr)) متفاوت است."
            report.summaryEN = "Possible DNS leak: Public IP country (\(clientCountry)) differs from DNS country (\(countriesStr))."
        } else {
            report.verdict = .safe
            report.summaryFA = "نشتی DNS مشاهده نشد — تمام درخواست‌های DNS با کشور IP شما (\(clientCountry)) همخوانی دارند."
            report.summaryEN = "No DNS leak detected — all DNS resolvers match your IP country (\(clientCountry))."
        }

        return report
    }

    private static func resolveHostViaSystemDNS(_ host: String) {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, nil, &hints, &res)
        if status == 0, let res {
            freeaddrinfo(res)
        }
    }
}
