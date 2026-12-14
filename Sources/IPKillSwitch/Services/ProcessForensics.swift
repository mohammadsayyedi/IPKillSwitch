import Foundation
import CryptoKit

/// Lightweight EDR-style process forensics:
/// - Parent process (PPID + name) and full command-line arguments via a single `ps` snapshot
/// - Cached SHA-256 binary hashing via CryptoKit
/// - macOS LaunchAgents / LaunchDaemons persistence detection
actor ProcessForensics {
    private var sha256Cache: [String: String] = [:]
    private var persistenceIndex: [(plistPath: String, contentLower: String)] = []
    private var lastPersistenceScan: Date = .distantPast

    struct PSProcessSnapshot {
        let pid: Int32
        let ppid: Int32
        let commandLine: String
        let comm: String
    }

    /// Captures a single fast snapshot of all running processes (PID, PPID, full args).
    func captureProcessTable() async -> [Int32: PSProcessSnapshot] {
        let result = await ShellRunner.run("/bin/ps", arguments: ["-ax", "-o", "pid=,ppid=,args="], timeout: 4.0)
        guard result.exitCode == 0 else { return [:] }

        var table: [Int32: PSProcessSnapshot] = [:]
        for line in result.stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 3,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]) else {
                continue
            }
            let args = String(parts[2])
            let firstToken = args.split(separator: " ", maxSplits: 1).first.map(String.init) ?? args
            let comm = URL(fileURLWithPath: firstToken).lastPathComponent
            table[pid] = PSProcessSnapshot(pid: pid, ppid: ppid, commandLine: args, comm: comm)
        }
        return table
    }

    /// Builds `ProcessForensicInfo` for a PID using the snapshot, cached SHA-256, and LaunchAgent/Daemon index.
    func inspect(pid: Int32, executablePath: String, snapshot: [Int32: PSProcessSnapshot]) async -> ProcessForensicInfo {
        await refreshPersistenceIndexIfNeeded()

        let entry = snapshot[pid]
        let ppid = entry?.ppid ?? 0
        let parentName = snapshot[ppid]?.comm ?? (ppid == 1 ? "launchd" : "Unknown")
        let cmdLine = entry?.commandLine ?? executablePath

        let hash = computeSHA256(path: executablePath)
        let persistence = findPersistenceMatches(executablePath: executablePath)

        return ProcessForensicInfo(
            parentPID: ppid,
            parentName: parentName,
            commandLine: cmdLine,
            sha256: hash,
            persistencePaths: persistence
        )
    }

    private func computeSHA256(path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        if let cached = sha256Cache[path] {
            return cached.isEmpty ? nil : cached
        }
        guard FileManager.default.isReadableFile(atPath: path) else {
            sha256Cache[path] = ""
            return nil
        }
        // Skip huge files (> 80 MB) to keep scans snappy
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           let size = attrs[.size] as? UInt64,
           size > 80 * 1024 * 1024 {
            sha256Cache[path] = ""
            return nil
        }

        guard let handle = FileHandle(forReadingAtPath: path) else {
            sha256Cache[path] = ""
            return nil
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 64 * 1024)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}

        let digest = hasher.finalize()
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        sha256Cache[path] = hex
        return hex
    }

    private func refreshPersistenceIndexIfNeeded() async {
        // Re-index LaunchAgents / LaunchDaemons at most once every 5 minutes
        guard Date().timeIntervalSince(lastPersistenceScan) > 300 else { return }
        lastPersistenceScan = Date()

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dirs = [
            "\(home)/Library/LaunchAgents",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons"
        ]

        var index: [(String, String)] = []
        let fm = FileManager.default
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".plist") {
                let fullPath = "\(dir)/\(item)"
                if let data = fm.contents(atPath: fullPath),
                   let str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) {
                    index.append((fullPath, str.lowercased()))
                }
            }
        }
        persistenceIndex = index
    }

    private func findPersistenceMatches(executablePath: String) -> [String] {
        guard executablePath.hasPrefix("/"),
              !executablePath.hasPrefix("/System/"),
              !executablePath.hasPrefix("/usr/libexec/") else {
            return []
        }
        let lowerPath = executablePath.lowercased()
        return persistenceIndex.compactMap { entry in
            entry.contentLower.contains(lowerPath) ? entry.plistPath : nil
        }
    }
}
