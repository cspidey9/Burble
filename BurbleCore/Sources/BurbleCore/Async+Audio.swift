import Foundation

public struct TimeoutError: Error, Equatable, LocalizedError {
    public let seconds: Double
    public init(seconds: Double) { self.seconds = seconds }
    public var errorDescription: String? { "Timed out after \(seconds)s" }
}

/// Runs `operation`, throwing `TimeoutError` if it takes longer than `seconds`.
public func withTimeout<T: Sendable>(seconds: Double,
                                     operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw TimeoutError(seconds: seconds)
        }
        defer { group.cancelAll() }
        guard let first = try await group.next() else { throw TimeoutError(seconds: seconds) }
        return first
    }
}

public enum AudioAnalysis {
    public static let sampleRate: Double = 16_000

    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    public static func duration(of samples: [Float]) -> TimeInterval {
        Double(samples.count) / sampleRate
    }

    /// Too short or too quiet to be speech. Skipping these avoids Whisper's
    /// habit of hallucinating "Thank you." on silence.
    public static func isLikelySilence(_ samples: [Float],
                                       minDuration: TimeInterval = 0.3,
                                       rmsThreshold: Float = 0.004) -> Bool {
        duration(of: samples) < minDuration || rms(samples) < rmsThreshold
    }
}

public enum TranscriptFilter {
    /// Phrases Whisper commonly invents for near-silent audio.
    static let hallucinations: Set<String> = [
        "thank you", "thank you.", "thanks for watching", "thanks for watching!",
        "you", "bye.", "[blank_audio]", "[silence]", "(silence)",
    ]

    public static func clean(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return hallucinations.contains(trimmed.lowercased()) ? "" : trimmed
    }
}
