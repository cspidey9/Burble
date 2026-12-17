import Foundation
import FoundationModels
import BurbleCore

/// A language model that rewrites text: used for cleanup and for prompt mode.
protocol CleanupProvider: Sendable {
    /// - Parameter effort: "low" for light edits, "medium" for heavier rewrites (Claude only).
    func complete(system: String, user: String, effort: String) async throws -> String
    /// Fills in the parts of a structured prompt from a dictated request.
    func structuredPrompt(from transcript: String, preferredSpellings: [String]) async throws -> StructuredPrompt
    /// Faithful and Enhanced versions of the prompt in one request.
    func promptVariants(from transcript: String, preferredSpellings: [String]) async throws -> PromptVariants
    /// Whether prompt mode offers Faithful vs. Enhanced with this provider.
    var supportsEnhanced: Bool { get }
    /// Short name for timings, e.g. "Copilot CLI".
    var displayName: String { get }
    /// Time limits; command-line providers need longer because they start a process each time.
    var cleanupTimeout: Double { get }
    var promptTimeout: Double { get }
}

extension CleanupProvider {
    var supportsEnhanced: Bool { false }
    var cleanupTimeout: Double { 6 }
    var promptTimeout: Double { 25 }

    /// For models without native structured outputs: ask for JSON in the reply and extract it.
    func structuredPrompt(from transcript: String, preferredSpellings: [String]) async throws -> StructuredPrompt {
        let reply = try await complete(system: PromptStructurer.jsonInstructions(preferredSpellings: preferredSpellings),
                                       user: PromptStructurer.userMessage(for: transcript),
                                       effort: "medium")
        return try JSONExtractor.decode(StructuredPrompt.self, from: reply)
    }

    func promptVariants(from transcript: String, preferredSpellings: [String]) async throws -> PromptVariants {
        let reply = try await complete(system: PromptStructurer.variantsJSONInstructions(preferredSpellings: preferredSpellings),
                                       user: PromptStructurer.userMessage(for: transcript),
                                       effort: "medium")
        return try JSONExtractor.decode(PromptVariants.self, from: reply)
    }

    func clean(_ text: String, preferredSpellings: [String]) async throws -> String {
        try await complete(system: CleanupPrompt.instructions(preferredSpellings: preferredSpellings),
                           user: CleanupPrompt.userMessage(for: text),
                           effort: "low")
    }
}

/// Apple's on-device model (macOS 26, requires Apple Intelligence to be turned on).
/// Private and free; nothing leaves the Mac.
struct AppleFoundationCleanup: CleanupProvider {
    var displayName: String { "On-device" }

    static var isAvailable: Bool {
        // Apple Intelligence needs Apple silicon; don't touch the framework on Intel Macs.
        guard !WhisperKitEngine.isIntelMac else { return false }
        return SystemLanguageModel.default.isAvailable
    }

    static var unavailableReason: String? {
        if WhisperKitEngine.isIntelMac {
            return "Apple's on-device model needs a Mac with Apple silicon. Use Claude on this Mac."
        }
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

    /// Guided generation: the model must fill in these fields, so it can't copy a template.
    func structuredPrompt(from transcript: String, preferredSpellings: [String]) async throws -> StructuredPrompt {
        let session = LanguageModelSession(
            instructions: PromptStructurer.instructions(preferredSpellings: preferredSpellings)
        )
        let response = try await session.respond(to: PromptStructurer.userMessage(for: transcript),
                                                 generating: GeneratedPrompt.self)
        let g = response.content
        return StructuredPrompt(role: g.role, context: g.context,
                                materials: g.materials.map { .init(name: $0.name, description: $0.about) },
                                task: g.task, instructions: g.instructions, constraints: g.constraints,
                                examples: g.examples, outputFormat: g.outputFormat)
    }
}

@Generable
struct GeneratedPrompt {
    @Guide(description: "Background the speaker gave: what the project is, who it's for, why it matters. Empty if none.")
    var context: String
    @Guide(description: "One or two sentences stating the main goal, starting with an action verb such as Build, Write or Fix.")
    var task: String
    @Guide(description: "Each specific requirement or step the speaker gave, one per item, in their words where possible.")
    var instructions: [String]
    @Guide(description: "Limits the speaker gave, such as deadlines, length or scope. Usually empty.")
    var constraints: [String]
    @Guide(description: "What the answer should look like, only if the speaker said so. Usually empty.")
    var outputFormat: String
    @Guide(description: "Examples the speaker gave. Usually empty.")
    var examples: [String]
    @Guide(description: "Who the model should act as, only if the speaker explicitly asked for a role. Usually empty.")
    var role: String
    @Guide(description: "Things the speaker said they will paste or attach, such as an email or code. Usually empty.")
    var materials: [GeneratedMaterial]
}

@Generable
struct GeneratedMaterial {
    @Guide(description: "A short name such as email or code.")
    var name: String
    @Guide(description: "What will be pasted, in a few words.")
    var about: String
}

/// Claude via the Messages API. Only the transcript text is sent, never audio.
struct ClaudeCleanup: CleanupProvider {
    let apiKey: String
    let model: String

    var displayName: String { "Claude" }
    var supportsEnhanced: Bool { true }

    enum ClaudeError: LocalizedError {
        case http(Int, String?)
        var errorDescription: String? {
            switch self {
            case let .http(code, message): return "Claude API error \(code): \(message ?? "no details")"
            }
        }
    }

    /// Structured outputs: Claude must reply with JSON matching the prompt schema.
    func structuredPrompt(from transcript: String, preferredSpellings: [String]) async throws -> StructuredPrompt {
        let json = try await send(system: PromptStructurer.instructions(preferredSpellings: preferredSpellings),
                                  user: PromptStructurer.userMessage(for: transcript),
                                  effort: "medium",
                                  jsonSchema: PromptStructurer.jsonSchema())
        return try PromptStructurer.decode(json)
    }

    /// Faithful and Enhanced versions in one call (structured outputs).
    func promptVariants(from transcript: String, preferredSpellings: [String]) async throws -> PromptVariants {
        let json = try await send(system: PromptStructurer.variantsInstructions(preferredSpellings: preferredSpellings),
                                  user: PromptStructurer.userMessage(for: transcript),
                                  effort: "medium",
                                  jsonSchema: PromptStructurer.variantsJSONSchema())
        return try PromptStructurer.decodeVariants(json)
    }

    func complete(system: String, user: String, effort: String) async throws -> String {
        try await send(system: system, user: user, effort: effort, jsonSchema: nil)
    }

    private func send(system: String, user: String, effort: String, jsonSchema: [String: Any]?) async throws -> String {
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
            effort: effort,
            jsonSchema: jsonSchema
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw ClaudeError.http(status, ClaudeMessages.errorMessage(from: data))
        }
        return try ClaudeMessages.parseText(from: data)
    }
}

/// GitHub Copilot CLI (`copilot -p`), using the user's Copilot subscription.
/// Runs with no tools: shell commands and file writes are denied.
struct CopilotCLIProvider: CleanupProvider {
    let executable: String
    let model: String

    var displayName: String { "Copilot CLI" }
    var supportsEnhanced: Bool { true }
    var cleanupTimeout: Double { 20 }
    var promptTimeout: Double { 45 }

    enum CopilotError: LocalizedError {
        case failed(String)
        case empty

        var errorDescription: String? {
            switch self {
            case let .failed(message): return "Copilot CLI: \(message)"
            case .empty: return "Copilot CLI returned nothing."
            }
        }
    }

    func complete(system: String, user: String, effort: String) async throws -> String {
        let output = try await ProcessRunner.run(
            executable: executable,
            arguments: CopilotCLI.textArguments(prompt: CopilotCLI.combinedPrompt(system: system, user: user), model: model),
            timeout: 60)
        guard output.status == 0 else { throw CopilotError.failed(output.errorSummary) }
        let text = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw CopilotError.empty }
        return text
    }
}

/// Any local server that speaks the OpenAI chat-completions format, e.g. Kobashi
/// (http://127.0.0.1:18925/v1 with key PROXY_MANAGED) backed by a Copilot subscription.
struct OpenAICompatibleProvider: CleanupProvider {
    let baseURL: String
    let apiKey: String
    let model: String

    var displayName: String { "Local server" }
    var supportsEnhanced: Bool { true }
    var cleanupTimeout: Double { 10 }
    var promptTimeout: Double { 30 }

    enum ServerError: LocalizedError {
        case badURL
        case http(Int, String?)

        var errorDescription: String? {
            switch self {
            case .badURL: return "The local server address isn't a valid URL."
            case let .http(code, message): return "Local server error \(code): \(message ?? "no details")"
            }
        }
    }

    func complete(system: String, user: String, effort: String) async throws -> String {
        guard let url = OpenAIChat.url(base: baseURL, path: "chat/completions") else { throw ServerError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization") }
        request.httpBody = try OpenAIChat.requestBody(model: model, system: system, user: user)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ServerError.http(status, OpenAIChat.errorMessage(from: data)) }
        return try OpenAIChat.parseText(from: data)
    }

    /// Model IDs the server offers (`GET /models`).
    static func fetchModels(baseURL: String, apiKey: String) async throws -> [String] {
        guard let url = OpenAIChat.url(base: baseURL, path: "models") else { throw ServerError.badURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ServerError.http(status, OpenAIChat.errorMessage(from: data)) }
        return OpenAIChat.parseModels(from: data)
    }
}
