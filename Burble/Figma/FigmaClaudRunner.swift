import AppKit
import BurbleCore

/// Runs one FigmaClaud build: starts the `claude` command-line tool (Claude Code,
/// signed in with the user's Claude plan) with the Figma MCP tools, and reports
/// progress from its streamed output.
@MainActor
final class FigmaClaudRunner {
    /// Step label and number of tool calls so far.
    var onProgress: ((String, Int) -> Void)?
    /// Success flag and Claude's final message (or the error).
    var onFinish: ((Bool, String) -> Void)?

    private var process: Process?
    private var buffer = Data()
    private var errorOutput = Data()
    private var steps = 0
    private var lastText = ""
    private var result: (success: Bool, text: String)?
    private var stopRequested = false
    private var agent: BuildAgent = .claudeCode
    private var preflightProcess: Process?

    var isRunning: Bool { process?.isRunning == true }

    /// The `claude` executable: the user's setting if valid, otherwise the usual install locations.
    static func findClaude(preferred: String) -> String? {
        ExecutableLocator.find("claude", preferred: preferred)
    }

    func start(plan: FigmaBuildPlan, agent: BuildAgent, executable: String) throws {
        guard !isRunning else { return }
        self.agent = agent
        buffer = Data()
        errorOutput = Data()
        steps = 0
        lastText = ""
        result = nil
        stopRequested = false

        let folder = try Self.workFolder()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = agent == .claudeCode ? plan.arguments : plan.copilotArguments
        process.environment = FigmaBuildPlan.environment(from: ProcessInfo.processInfo.environment,
                                                         home: NSHomeDirectory())
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice

        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.consume(chunk) } }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.errorOutput.append(chunk) } }
        }
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(status: status, out: out, err: err) } }
        }

        try process.run()
        self.process = process
        onProgress?("Starting \(agent.label)", 0)
    }

    /// An empty folder to run in, so no project's CLAUDE.md or settings change the run.
    private static func workFolder() throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Burble/Build", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Step 1, read only: asks Claude Code what is selected and for a plan. Figma's editing
    /// tools are denied for this run, so it can't change the file.
    func preflight(_ check: FigmaPreflight, agent: BuildAgent, executable: String) async throws -> FigmaPreflightResult {
        if agent == .copilotCLI {
            // Copilot CLI: run to completion, then read the JSON object from its reply.
            let output = try await ProcessRunner.run(executable: executable, arguments: check.copilotArguments,
                                                     timeout: 180, onStart: { [weak self] process in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.preflightProcess = process } }
            })
            if output.wasSignaled { throw CancellationError() }
            guard output.status == 0 else {
                throw FigmaPreflightResult.ParseError.failed("Copilot CLI: " + output.errorSummary)
            }
            return try FigmaPreflightResult.parse(text: output.stdout)
        }
        let claudePath = executable
        let folder = try Self.workFolder()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: claudePath)
        process.arguments = check.arguments
        process.environment = FigmaBuildPlan.environment(from: ProcessInfo.processInfo.environment,
                                                         home: NSHomeDirectory())
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let out = Pipe()
        process.standardOutput = out
        let collected = DataBox()
        out.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { collected.append(chunk) }
        }

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<FigmaPreflightResult, Error>) in
            process.terminationHandler = { finished in
                out.fileHandleForReading.readabilityHandler = nil
                if let rest = try? out.fileHandleForReading.readToEnd() { collected.append(rest) }
                if finished.terminationReason == .uncaughtSignal {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                do {
                    continuation.resume(returning: try FigmaPreflightResult.parse(collected.data))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            do {
                try process.run()
                MainActor.assumeIsolated { self.preflightProcess = process }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    func stopPreflight() {
        if let preflightProcess, preflightProcess.isRunning { preflightProcess.terminate() }
        preflightProcess = nil
    }

    func stop() {
        guard let process, process.isRunning else { return }
        stopRequested = true
        process.terminate()
    }

    private func consume(_ chunk: Data) {
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            handle(line: String(decoding: lineData, as: UTF8.self))
        }
    }

    private func handle(line: String) {
        let events = agent == .claudeCode ? ClaudeStreamEvent.parse(line) : CopilotStreamEvent.parse(line)
        for event in events {
            switch event {
            case let .toolUse(_, label):
                steps += 1
                onProgress?(label, steps)
            case let .text(text):
                lastText = text
            case let .result(success, text, _):
                result = (success, text)
            }
        }
    }

    private func finish(status: Int32, out: Pipe, err: Pipe) {
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        if let rest = try? out.fileHandleForReading.readToEnd() { consume(rest) }
        if !buffer.isEmpty { handle(line: String(decoding: buffer, as: UTF8.self)); buffer = Data() }
        process = nil

        if stopRequested {
            onFinish?(false, "Stopped.")
        } else if let result {
            onFinish?(result.success, result.text.isEmpty ? lastText : result.text)
        } else if agent == .copilotCLI, status == 0 {
            // Copilot's event format isn't fully documented; a clean exit means the build finished.
            onFinish?(true, lastText.isEmpty ? "Build finished." : lastText)
        } else {
            let stderr = String(decoding: errorOutput, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let tail = stderr.split(separator: "\n").suffix(3).joined(separator: " ")
            onFinish?(false, tail.isEmpty ? "\(agent.label) exited with status \(status)." : tail)
        }
    }
}

/// Thread-safe byte buffer for collecting a process's output.
private final class DataBox: @unchecked Sendable {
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
}

/// Gets the open Figma file's link by pressing Figma's Copy-link shortcut (⌘L)
/// and reading the clipboard, then puts the user's clipboard back.
@MainActor
enum FigmaLinkGrabber {
    static let figmaBundleIDs: Set<String> = ["com.figma.Desktop", "com.figma.agent"]
    private static let lKeyCode: CGKeyCode = 37

    static func grab() async -> FigmaLink? {
        let pasteboard = NSPasteboard.general
        let saved = TextInserter.snapshot(pasteboard)
        let before = pasteboard.changeCount

        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: lKeyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: lKeyCode, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        // Give Figma a moment to write the link.
        for _ in 0..<10 where pasteboard.changeCount == before {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }

        let copied = pasteboard.string(forType: .string).flatMap(FigmaLink.parse)
        if pasteboard.changeCount != before {
            pasteboard.clearContents()
            if !saved.isEmpty { pasteboard.writeObjects(saved) }
        }
        // If the shortcut didn't copy anything, a Figma link the user copied earlier still works.
        return copied
    }
}
