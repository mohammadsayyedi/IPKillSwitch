import Foundation

struct ShellResult {
    let stdout: String
    let stderr: String
    let exitCode: Int32
}

enum ShellRunner {
    static func run(_ executablePath: String, arguments: [String] = [], timeout: TimeInterval = 8.0) async -> ShellResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: ShellResult(stdout: "", stderr: error.localizedDescription, exitCode: -1))
                    return
                }

                // Read pipes on background queues to avoid pipe buffer deadlocks
                var outData = Data()
                var errData = Data()
                let group = DispatchGroup()

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                let deadline = DispatchTime.now() + timeout
                if group.wait(timeout: deadline) == .timedOut {
                    process.terminate()
                }

                process.waitUntilExit()
                let stdout = String(data: outData, encoding: .utf8) ?? ""
                let stderr = String(data: errData, encoding: .utf8) ?? ""
                continuation.resume(returning: ShellResult(stdout: stdout, stderr: stderr, exitCode: process.terminationStatus))
            }
        }
    }

    /// Runs a shell script with macOS Administrator privilege prompt via osascript.
    static func runPrivileged(_ shellCommand: String) async -> ShellResult {
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        return await run("/usr/bin/osascript", arguments: ["-e", script], timeout: 30.0)
    }
}
