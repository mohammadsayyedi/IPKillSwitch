import Foundation
import Darwin
import CryptoKit

actor SignatureInspector {
    private var signatureCache: [String: CodeSignatureStatus] = [:]
    private var sha256Cache: [String: String] = [:]
    private var pathCache: [Int32: String] = [:]

    nonisolated static func executablePath(for pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let result = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        if result > 0 {
            return String(cString: buffer)
        }
        return ""
    }

    func inspectPath(for pid: Int32, fallbackName: String) -> String {
        let path = Self.executablePath(for: pid)
        if !path.isEmpty {
            pathCache[pid] = path
            return path
        }
        if let cached = pathCache[pid] {
            return cached
        }
        return fallbackName
    }

    /// Computes and caches SHA-256 hash of a binary on disk (skips files > 150MB to stay fast).
    func sha256Hash(for executablePath: String) -> String? {
        guard executablePath.hasPrefix("/") else { return nil }
        if let cached = sha256Cache[executablePath] {
            return cached.isEmpty ? nil : cached
        }

        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: executablePath),
              let fileSize = attrs[.size] as? UInt64,
              fileSize > 0, fileSize < 150 * 1024 * 1024,
              let handle = FileHandle(forReadingAtPath: executablePath) else {
            sha256Cache[executablePath] = ""
            return nil
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 256 * 1024)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}

        let digest = hasher.finalize()
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        sha256Cache[executablePath] = hex
        return hex
    }

    func signatureStatus(for executablePath: String) async -> CodeSignatureStatus {
        guard !executablePath.isEmpty, executablePath.hasPrefix("/") else {
            return .unknown
        }

        if let cached = signatureCache[executablePath] {
            return cached
        }

        let result = await ShellRunner.run("/usr/bin/codesign", arguments: ["-dv", "--verbose=2", executablePath], timeout: 4.0)
        let output = result.stderr + "\n" + result.stdout

        let status: CodeSignatureStatus
        if result.exitCode != 0 {
            if output.localizedCaseInsensitiveContains("code object is not signed at all") {
                status = .unsigned
            } else if output.localizedCaseInsensitiveContains("invalid") || output.localizedCaseInsensitiveContains("modified") {
                status = .invalid
            } else {
                status = .unknown
            }
        } else {
            if output.contains("Authority=Software Signing") || output.contains("Authority=Apple Code Signing Certification Authority") {
                status = .appleSigned
            } else if output.contains("Signature=adhoc") {
                status = .adHoc
            } else if let authorityLine = output
                .components(separatedBy: .newlines)
                .first(where: { $0.hasPrefix("Authority=") }) {
                let auth = authorityLine.replacingOccurrences(of: "Authority=", with: "").trimmingCharacters(in: .whitespaces)
                status = .developerSigned(authority: auth)
            } else {
                status = .adHoc
            }
        }

        signatureCache[executablePath] = status
        return status
    }

    func clearCache() {
        signatureCache.removeAll()
        sha256Cache.removeAll()
        pathCache.removeAll()
    }
}
