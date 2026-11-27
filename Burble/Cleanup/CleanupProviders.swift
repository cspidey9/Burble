import Foundation
import FoundationModels
import BurbleCore

/// A language model that rewrites text: used for cleanup and for prompt mode.
protocol CleanupProvider: Sendable {
    /// - Parameter effort: "low" for light edits, "medium" for heavier rewrites (Claude only).
    func complete(system: String, user: String, effort: String) async throws -> String
}

extension CleanupProvider {
    func clean(_ text: String, preferredSpellings: [String]) async throws -> String {
        try await complete(system: CleanupPrompt.instructions(preferredSpellings: preferredSpellings),
                           user: CleanupPrompt.userMessage(for: text),
                           effort: "low")
    }

    func structurePrompt(_ text: String, preferredSpellings: [String]) async throws -> String {
        try await complete(system: PromptStructurer.instructions(preferredSpellings: preferredSpellings),
                           user: PromptStructurer.userMessage(for: text),
                           effort: "medium")
    }
}

/// Apple's on-device model (macOS 26, requires Apple Intelligence to be turned on).
/// Private and free; nothing leaves the Mac.
struct AppleFoundationCleanup: CleanupProvider {
    static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in System Settings to use on-device cleanup."
        case .unavailable(.modelNotReady):
            return "Apple's on-device model is still downloading."
        case .unavailable(.deviceNotEligible):
            return "This Mac can't run Apple's on-device model."
        case .unavailable:
            return "Apple's on-device model is unavailable."
        }
    }

    func complete(system: String, user: String, effort: String) async throws -> String {
        let session = LanguageModelSession(instructions: system)
        let response = try await session.respond(to: user)
        return response.content
    }
}

/// Claude via the Messages API. Only the transcript text is sent, never audio.
struct ClaudeCleanup: CleanupProvider {
    let apiKey: String
    let model: String

    enum ClaudeError: LocalizedError {
        case http(Int, String?)
        var errorDescription: String? {
            switch self {
            case let .http(code, message): return "Claude API error \(code): \(message ?? "no details")"
            }
        }
    }

    func complete(system: String, user: String, effort: String) async throws -> String {
        var request = URLRequest(url: ClaudeMessages.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(ClaudeMessages.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.httpBody = try ClaudeMessages.requestBody(
            model: model,
            system: system,
            userText: user,
            effort: effort
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw ClaudeError.http(status, ClaudeMessages.errorMessage(from: data))
        }
        return try ClaudeMessages.parseText(from: data)
    }
}
