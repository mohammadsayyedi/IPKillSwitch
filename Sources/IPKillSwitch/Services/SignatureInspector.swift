import Foundation
import Darwin

actor SignatureInspector {
    private var signatureCache: [String: CodeSignatureStatus] = [:]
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

    func signatureStatus(for executablePath: String) async -> CodeSignatureStatus {
        guard !executablePath.isEmpty, executablePath.hasPrefix("/") else {
            return .unknown
        }

        if let cached = signatureCache[executablePath] {
            return cached
        }

        // System binaries under /System/Library or /usr/libexec signed by Apple
        let result = await ShellRunner.run("/usr/bin/codesign", arguments: ["-dv", "--verbose=2", executablePath], timeout: 4.0)
        // codesign prints signature details to stderr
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
        pathCache.removeAll()
    }
}
