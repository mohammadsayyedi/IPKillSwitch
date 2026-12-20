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
    case downloading(progress: Double)
    case installing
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

    /// Downloads the release .zip asset, extracts IPKillSwitch.app, and spawns a helper to swap & relaunch.
    func downloadAndPrepareInstall(
        release: ReleaseInfo,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard let downloadURL = release.downloadURL else {
            throw NSError(domain: "UpdateChecker", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "No .zip release bundle attached to \(release.tagName)."
            ])
        }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPKillSwitch-Update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let zipPath = tempRoot.appendingPathComponent("update.zip")
        let extractDir = tempRoot.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        var request = URLRequest(url: downloadURL)
        request.timeoutInterval = 120
        request.setValue("IPKillSwitch/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw NSError(domain: "UpdateChecker", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Failed to download update archive."
            ])
        }

        let expectedLength = http.expectedContentLength
        FileManager.default.createFile(atPath: zipPath.path, contents: nil)
        let handle = try FileHandle(forWritingTo: zipPath)
        defer { try? handle.close() }

        var downloaded: Int64 = 0
        var buffer = Data()
        buffer.reserveCapacity(65536)

        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 65536 {
                handle.write(buffer)
                downloaded += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if expectedLength > 0 {
                    onProgress(min(0.95, Double(downloaded) / Double(expectedLength)))
                }
            }
        }
        if !buffer.isEmpty {
            handle.write(buffer)
        }
        onProgress(1.0)

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-xk", zipPath.path, extractDir.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            throw NSError(domain: "UpdateChecker", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Failed to extract update archive."
            ])
        }

        guard let enumerator = FileManager.default.enumerator(
            at: extractDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw NSError(domain: "UpdateChecker", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "Could not inspect extracted archive."
            ])
        }

        for case let url as URL in enumerator {
            if url.pathExtension == "app",
               FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/MacOS/IPKillSwitch").path) {
                return url
            }
        }

        throw NSError(domain: "UpdateChecker", code: 5, userInfo: [
            NSLocalizedDescriptionKey: "IPKillSwitch.app was not found inside the downloaded archive."
        ])
    }

    static func isEphemeralAppPath(_ path: String) -> Bool {
        path.contains("/AppTranslocation/")
            || path.hasPrefix("/private/var/folders/")
            || path.hasPrefix("/var/folders/")
            || path.hasPrefix("/Volumes/")
    }

    func launchSwapAndRelaunch(newAppURL: URL) throws {
        let currentAppPath = Bundle.main.bundlePath
        guard currentAppPath.hasSuffix(".app") else {
            throw NSError(domain: "UpdateChecker", code: 6, userInfo: [
                NSLocalizedDescriptionKey: "Auto-install requires running from IPKillSwitch.app."
            ])
        }

        // If running from an App Translocation mount, temp folder, or DMG,
        // install into /Applications/IPKillSwitch.app so macOS won't force-unmount the binary.
        let targetAppPath = Self.isEphemeralAppPath(currentAppPath)
            ? "/Applications/IPKillSwitch.app"
            : currentAppPath

        let pid = ProcessInfo.processInfo.processIdentifier
        let targetParent = (targetAppPath as NSString).deletingLastPathComponent
        let isWritable = FileManager.default.isWritableFile(atPath: targetParent)

        func esc(_ p: String) -> String { "'\(p.replacingOccurrences(of: "'", with: "'\\''"))'" }
        let eTarget = esc(targetAppPath)
        let eNew = esc(newAppURL.path)
        let eBackup = esc("\(targetAppPath).backup")

        let script: String
        if isWritable {
            script = """
            while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
            rm -rf \(eBackup)
            if [ -e \(eTarget) ]; then mv \(eTarget) \(eBackup); fi
            if cp -R \(eNew) \(eTarget); then
                xattr -dr com.apple.quarantine \(eTarget) 2>/dev/null || true
                rm -rf \(eBackup)
                open -n \(eTarget)
            else
                if [ -e \(eBackup) ]; then mv \(eBackup) \(eTarget); fi
                open -n \(eTarget)
            fi
            """
        } else {
            let adminCmd = "rm -rf \(eBackup) && ( [ ! -e \(eTarget) ] || mv \(eTarget) \(eBackup) ) && cp -R \(eNew) \(eTarget) && (xattr -dr com.apple.quarantine \(eTarget) 2>/dev/null || true) && rm -rf \(eBackup)"
            let eAS = adminCmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            script = """
            while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
            /usr/bin/osascript -e 'do shell script "\(eAS)" with administrator privileges'
            open -n \(eTarget)
            """
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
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
