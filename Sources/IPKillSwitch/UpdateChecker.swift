import Foundation

struct ReleaseInfo: Equatable {
    let version: String
    let tagName: String
    let title: String
    let notes: String
    let htmlURL: URL
    let downloadURL: URL?
    let publishedAt: String?
}

enum UpdateCheckState: Equatable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case updateAvailable(ReleaseInfo)
    case error(String)
}

final class UpdateChecker {
    static let repoOwner = "mohammadsayyedi"
    static let repoName = "IPKillSwitch"
    static let releasesPageURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases")!

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    func checkLatestRelease(currentVersion: String) async -> UpdateCheckState {
        guard let url = URL(string: "https://api.github.com/repos/\(Self.repoOwner)/\(Self.repoName)/releases/latest") else {
            return .error("Invalid GitHub Releases URL")
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("IPKillSwitch/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .error("Invalid server response")
            }

            if http.statusCode == 404 {
                return await checkLatestTagFallback(currentVersion: currentVersion)
            }

            guard (200...299).contains(http.statusCode) else {
                return .error("GitHub API HTTP \(http.statusCode)")
            }

            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tagName = json["tag_name"] as? String else {
                return .error("Unable to parse release metadata")
            }

            let remoteVersion = Self.normalizeVersion(tagName)
            let localVersion = Self.normalizeVersion(currentVersion)

            if Self.compareVersions(remoteVersion, localVersion) > 0 {
                let title = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let body = (json["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let htmlString = (json["html_url"] as? String) ?? Self.releasesPageURL.absoluteString
                let htmlURL = URL(string: htmlString) ?? Self.releasesPageURL
                let publishedAt = json["published_at"] as? String

                var assetDownloadURL: URL? = nil
                if let assets = json["assets"] as? [[String: Any]] {
                    for asset in assets {
                        if let name = asset["name"] as? String,
                           name.lowercased().hasSuffix(".zip"),
                           let dl = asset["browser_download_url"] as? String,
                           let dlURL = URL(string: dl) {
                            assetDownloadURL = dlURL
                            break
                        }
                    }
                }

                let info = ReleaseInfo(
                    version: remoteVersion,
                    tagName: tagName,
                    title: (title?.isEmpty == false) ? title! : tagName,
                    notes: body,
                    htmlURL: htmlURL,
                    downloadURL: assetDownloadURL,
                    publishedAt: publishedAt
                )
                return .updateAvailable(info)
            } else {
                return .upToDate(checkedAt: Date())
            }
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private func checkLatestTagFallback(currentVersion: String) async -> UpdateCheckState {
        guard let url = URL(string: "https://api.github.com/repos/\(Self.repoOwner)/\(Self.repoName)/tags?per_page=10") else {
            return .upToDate(checkedAt: Date())
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("IPKillSwitch/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return .upToDate(checkedAt: Date())
        }

        let tags = arr.compactMap { $0["name"] as? String }
        guard let newestTag = tags.max(by: { Self.compareVersions($0, $1) < 0 }) else {
            return .upToDate(checkedAt: Date())
        }

        let remoteVersion = Self.normalizeVersion(newestTag)
        let localVersion = Self.normalizeVersion(currentVersion)
        if Self.compareVersions(remoteVersion, localVersion) > 0 {
            let info = ReleaseInfo(
                version: remoteVersion,
                tagName: newestTag,
                title: newestTag,
                notes: "",
                htmlURL: Self.releasesPageURL,
                downloadURL: nil,
                publishedAt: nil
            )
            return .updateAvailable(info)
        }
        return .upToDate(checkedAt: Date())
    }

    static func normalizeVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("v") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// Returns > 0 if lhs > rhs, < 0 if lhs < rhs, 0 if equal.
    static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        let a = normalizeVersion(lhs).split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let b = normalizeVersion(rhs).split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv {
                return av > bv ? 1 : -1
            }
        }
        return 0
    }
}
