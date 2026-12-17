import Foundation
import BurbleCore

/// Finds command-line tools such as `claude` and `copilot` in the usual install locations.
/// Apps opened from Finder get a minimal PATH, so this looks in each folder directly.
enum ExecutableLocator {
    static func find(_ name: String, preferred: String = "") -> String? {
        let home = NSHomeDirectory()
        let expanded = preferred.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "~", with: home)
        let candidates = [expanded,
                          "\(home)/.local/bin/\(name)",
                          "/opt/homebrew/bin/\(name)",
                          "/usr/local/bin/\(name)",
                          "\(home)/.npm-global/bin/\(name)",
                          "\(home)/.claude/local/\(name)"]
        return candidates.first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// Runs a command-line tool to completion and collects its output.
enum ProcessRunner {
    struct Output {
        var status: Int32
        var stdout: String
        var stderr: String
        var timedOut: Bool
        /// Ended by a signal, e.g. stopped by the user.
        var wasSignaled: Bool

        /// The last few lines of stderr (or stdout), for error messages.
        var errorSummary: String {
            let source = stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? stdout : stderr
            let tail = source.split(separator: "\n").suffix(3).joined(separator: " ")
            return tail.isEmpty ? "exited with status \(status)" : String(tail.prefix(300))
        }
    }

    enum RunError: LocalizedError {
        case timedOut(String, Double)
        var errorDescription: String? {
            switch self {
            case let .timedOut(name, seconds): return "\(name) didn't finish within \(Int(seconds)) seconds."
            }
        }
    }

    /// An empty folder to run in, so no project's settings change the run.
    static func workFolder() throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Burble/Agent", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// - Parameter onStart: receives the process, e.g. so the caller can stop it.
    static func run(executable: String, arguments: [String], timeout: Double,
                    onStart: (@Sendable (Process) -> Void)? = nil) async throws -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = FigmaBuildPlan.environment(from: ProcessInfo.processInfo.environment,
                                                         home: NSHomeDirectory())
        process.currentDirectoryURL = try workFolder()
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let stdout = OutputBuffer()
        let stderr = OutputBuffer()
        let timedOut = OutputFlag()
        out.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { stdout.append(chunk) }
        }
        err.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { stderr.append(chunk) }
        }

        let name = URL(fileURLWithPath: executable).lastPathComponent
        let output: Output = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { finished in
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                if let rest = try? out.fileHandleForReading.readToEnd() { stdout.append(rest) }
                if let rest = try? err.fileHandleForReading.readToEnd() { stderr.append(rest) }
                continuation.resume(returning: Output(status: finished.terminationStatus,
                                                      stdout: stdout.text, stderr: stderr.text,
                                                      timedOut: timedOut.isSet,
                                                      wasSignaled: finished.terminationReason == .uncaughtSignal))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
                return
            }
            onStart?(process)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning {
                    timedOut.set()
                    process.terminate()
                }
            }
        }
        if output.timedOut { throw RunError.timedOut(name, timeout) }
        return output
    }
}

/// Thread-safe byte buffer for collecting a process's output.
final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func append(_ chunk: Data) {
        lock.lock()
        storage.append(chunk)
        lock.unlock()
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var text: String { String(decoding: data, as: UTF8.self) }
}

final class OutputFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
