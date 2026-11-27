import Foundation

/// One Build run, kept in the Build history.
public struct BuildRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable {
        case running, succeeded, failed, stopped
    }

    public struct Step: Codable, Equatable, Sendable {
        public var date: Date
        public var label: String

        public init(date: Date, label: String) {
            self.date = date
            self.label = label
        }
    }

    public var id: UUID
    public var startedAt: Date
    public var finishedAt: Date?
    public var frameName: String
    public var fileKey: String
    public var nodeID: String?
    /// Link to the frame, opens in Figma.
    public var url: String
    /// The prompt Claude Code was given.
    public var prompt: String
    /// The plan the user approved.
    public var plan: String
    public var model: String
    public var status: Status
    /// Claude's final message, or the error.
    public var message: String
    public var steps: [Step]

    public init(id: UUID = UUID(), startedAt: Date = Date(), frameName: String, fileKey: String,
                nodeID: String?, url: String, prompt: String, plan: String, model: String) {
        self.id = id
        self.startedAt = startedAt
        self.finishedAt = nil
        self.frameName = frameName
        self.fileKey = fileKey
        self.nodeID = nodeID
        self.url = url
        self.prompt = prompt
        self.plan = plan
        self.model = model
        self.status = .running
        self.message = ""
        self.steps = []
    }

    public var duration: TimeInterval? {
        finishedAt.map { $0.timeIntervalSince(startedAt) }
    }

    public var displayFrameName: String {
        frameName.isEmpty ? "Selected frame" : frameName
    }

    /// The latest step, or a placeholder while starting.
    public var currentStep: String {
        steps.last?.label ?? "Starting Claude Code"
    }

    /// Records a tool call. Repeats of the same step are kept, since the count shows progress.
    public mutating func addStep(_ label: String, at date: Date = Date()) {
        steps.append(Step(date: date, label: label))
    }

    public mutating func finish(_ status: Status, message: String, at date: Date = Date()) {
        self.status = status
        self.message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        finishedAt = date
    }

    /// A short line for the menu, e.g. "✓ Replaced the placeholder in the Copilot pane…".
    public func menuSummary(maxLength: Int = 45) -> String {
        switch status {
        case .running:
            return Self.truncate("Building in “\(displayFrameName)” · step \(steps.count)", maxLength + 10)
        case .succeeded:
            return "✓ " + Self.truncate(firstSentence(of: message, fallback: "Built in \(displayFrameName)"), maxLength)
        case .failed:
            return "⚠︎ " + Self.truncate(firstSentence(of: message, fallback: "Build failed"), maxLength)
        case .stopped:
            return "■ " + Self.truncate("Stopped in \(displayFrameName)", maxLength)
        }
    }

    /// The prompt on one line, without XML tags, for list rows.
    public func promptPreview(maxLength: Int = 90) -> String {
        let withoutTags = prompt.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let oneLine = withoutTags.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return Self.truncate(oneLine.isEmpty ? "(no prompt)" : oneLine, maxLength)
    }

    private func firstSentence(of text: String, fallback: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        if let end = trimmed.firstIndex(where: { ".!?\n".contains($0) }) {
            let sentence = trimmed[..<end].trimmingCharacters(in: .whitespaces)
            if !sentence.isEmpty { return sentence }
        }
        return trimmed
    }

    static func truncate(_ text: String, _ maxLength: Int) -> String {
        guard text.count > maxLength, maxLength > 1 else { return text }
        let cut = text.prefix(maxLength - 1)
        // Prefer ending on a word boundary.
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > maxLength / 2 {
            return String(cut[..<space]) + "…"
        }
        return String(cut) + "…"
    }
}

/// Keeps the most recent builds, newest first.
public enum BuildHistory {
    public static let limit = 30

    public static func upserting(_ record: BuildRecord, into records: [BuildRecord]) -> [BuildRecord] {
        var list = records.filter { $0.id != record.id }
        list.insert(record, at: 0)
        list.sort { $0.startedAt > $1.startedAt }
        return Array(list.prefix(limit))
    }

    /// Builds left "running" by a quit or crash can't still be running.
    public static func markingInterrupted(_ records: [BuildRecord]) -> [BuildRecord] {
        records.map { record in
            guard record.status == .running else { return record }
            var copy = record
            copy.finish(.stopped, message: "Burble quit while this build was running.",
                        at: record.steps.last?.date ?? record.startedAt)
            return copy
        }
    }
}
