import Foundation
import AppKit

struct GitHubReleaseAsset: Codable, Equatable {
    let name: String
    let browserDownloadURL: String
    let size: Int64

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}

struct GitHubReleaseInfo: Equatable {
    let tagName: String
    let version: String
    let title: String
    let releaseNotes: String
    let htmlURL: URL
    let publishedAt: String
    let zipAsset: GitHubReleaseAsset?
}

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case available(GitHubReleaseInfo)
    case downloading(progress: Double)
    case installing
    case failed(String)
}

enum AppUpdaterError: LocalizedError {
    case noReleasesPublished
    case invalidResponse
    case missingZipAsset
    case notRunningFromAppBundle
    case extractionFailed(String)
    case appBundleNotFoundInArchive

    var errorDescription: String? {
        switch self {
        case .noReleasesPublished:
            return "No GitHub Releases published yet."
        case .invalidResponse:
            return "Could not parse GitHub Releases response."
        case .missingZipAsset:
            return "Latest GitHub Release does not contain a downloadable .zip app bundle."
        case .notRunningFromAppBundle:
            return "Auto-install only works when running from IPKillSwitch.app. Open the GitHub Release page to download manually."
        case .extractionFailed(let msg):
            return "Failed to extract update archive: \(msg)"
        case .appBundleNotFoundInArchive:
            return "Could not find IPKillSwitch.app inside the downloaded release archive."
        }
    }
}

actor AppUpdaterService {
    static let repoOwner = "mohammadsayyedi"
    static let repoName = "IPKillSwitch"

    static var latestReleaseAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest")!
    }

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.1.0"
    }

    private struct RawGitHubRelease: Codable {
        let tagName: String
        let name: String?
        let body: String?
        let htmlURL: String
        let publishedAt: String?
        let assets: [GitHubReleaseAsset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case htmlURL = "html_url"
            case publishedAt = "published_at"
            case assets
        }
    }

    func fetchLatestRelease() async throws -> GitHubReleaseInfo {
        var request = URLRequest(url: Self.latestReleaseAPIURL)
        request.timeoutInterval = 10.0
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("IPKillSwitch-macOS/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdaterError.invalidResponse
        }
        if http.statusCode == 404 {
            throw AppUpdaterError.noReleasesPublished
        }
        guard (200...299).contains(http.statusCode) else {
            throw NSError(
                domain: "AppUpdater",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "GitHub API returned HTTP \(http.statusCode)"]
            )
        }

        let raw = try JSONDecoder().decode(RawGitHubRelease.self, from: data)
        guard let pageURL = URL(string: raw.htmlURL) else {
            throw AppUpdaterError.invalidResponse
        }

        let normalizedVersion = Self.normalizeVersion(raw.tagName)
        let zipAsset = raw.assets.first { asset in
            asset.name.lowercased().hasSuffix(".zip")
        }

        return GitHubReleaseInfo(
            tagName: raw.tagName,
            version: normalizedVersion,
            title: (raw.name?.isEmpty == false ? raw.name! : raw.tagName),
            releaseNotes: raw.body ?? "",
            htmlURL: pageURL,
            publishedAt: raw.publishedAt ?? "",
            zipAsset: zipAsset
        )
    }

    func downloadAndExtract(
        release: GitHubReleaseInfo,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard let asset = release.zipAsset, let downloadURL = URL(string: asset.browserDownloadURL) else {
            throw AppUpdaterError.missingZipAsset
        }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPKillSwitch-Update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let zipPath = tempRoot.appendingPathComponent(asset.name)
        let extractDir = tempRoot.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        var request = URLRequest(url: downloadURL)
        request.timeoutInterval = 120.0
        request.setValue("IPKillSwitch-macOS/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw AppUpdaterError.invalidResponse
        }

        let expectedLength = max(http.expectedContentLength, asset.size)
        FileManager.default.createFile(atPath: zipPath.path, contents: nil)
        let fileHandle = try FileHandle(forWritingTo: zipPath)
        defer { try? fileHandle.close() }

        var downloaded: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(65536)

        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 65536 {
                fileHandle.write(buffer)
                downloaded += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if expectedLength > 0 {
                    onProgress(min(0.95, Double(downloaded) / Double(expectedLength)))
                }
            }
        }
        if !buffer.isEmpty {
            fileHandle.write(buffer)
            downloaded += Int64(buffer.count)
        }
        onProgress(1.0)

        let extractResult = await ShellRunner.run(
            "/usr/bin/ditto",
            arguments: ["-xk", zipPath.path, extractDir.path],
            timeout: 30.0
        )
        guard extractResult.exitCode == 0 else {
            throw AppUpdaterError.extractionFailed(extractResult.stderr)
        }

        guard let foundApp = findAppBundle(in: extractDir) else {
            throw AppUpdaterError.appBundleNotFoundInArchive
        }
        return foundApp
    }

    nonisolated func launchSwapAndRelaunch(newAppURL: URL) throws {
        let currentAppPath = Bundle.main.bundlePath
        guard currentAppPath.hasSuffix(".app") else {
            throw AppUpdaterError.notRunningFromAppBundle
        }

        let pid = ProcessInfo.processInfo.processIdentifier
        let targetParent = (currentAppPath as NSString).deletingLastPathComponent
        let isWritable = FileManager.default.isWritableFile(atPath: targetParent)

        let escapedTarget = Self.shellEscape(currentAppPath)
        let escapedNew = Self.shellEscape(newAppURL.path)
        let escapedBackup = Self.shellEscape("\(currentAppPath).backup")

        let script: String
        if isWritable {
            script = """
            while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
            rm -rf \(escapedBackup)
            mv \(escapedTarget) \(escapedBackup)
            if cp -R \(escapedNew) \(escapedTarget); then
                xattr -dr com.apple.quarantine \(escapedTarget) 2>/dev/null || true
                rm -rf \(escapedBackup)
                open -n \(escapedTarget)
            else
                mv \(escapedBackup) \(escapedTarget)
                open -n \(escapedTarget)
            fi
            """
        } else {
            let adminCmd = "rm -rf \(escapedBackup) && mv \(escapedTarget) \(escapedBackup) && cp -R \(escapedNew) \(escapedTarget) && xattr -dr com.apple.quarantine \(escapedTarget) 2>/dev/null || true && rm -rf \(escapedBackup)"
            let escapedAppleScript = adminCmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            script = """
            while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
            /usr/bin/osascript -e 'do shell script "\(escapedAppleScript)" with administrator privileges'
            open -n \(escapedTarget)
            """
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    private func findAppBundle(in directory: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for case let url as URL in enumerator {
            if url.pathExtension == "app" {
                let execURL = url.appendingPathComponent("Contents/MacOS/IPKillSwitch")
                if FileManager.default.fileExists(atPath: execURL.path) {
                    return url
                }
            }
        }
        return nil
    }

    static func normalizeVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let a = normalizeVersion(candidate).split(separator: ".").map { Int($0) ?? 0 }
        let b = normalizeVersion(current).split(separator: ".").map { Int($0) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv {
                return av > bv
            }
        }
        return false
    }

    nonisolated private static func shellEscape(_ path: String) -> String {
        "'\(path.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
