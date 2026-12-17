import Foundation

/// Which hotkey started a dictation.
public enum DictationMode: String, Codable, Sendable {
    /// Paste what was said (optionally cleaned up).
    case dictation
    /// Turn what was said into a structured, XML-tagged prompt for an AI model.
    case prompt
    /// Write a prompt, then build it in the selected Figma frame (Build).
    case build
}

/// The parts of a well-structured prompt, filled in by a model from the user's
/// dictation. Burble renders the XML itself, so the model never has a template
/// to copy and the tags are always well formed.
public struct StructuredPrompt: Codable, Equatable, Sendable {
    public struct Material: Codable, Equatable, Sendable {
        /// Short tag-style name, e.g. "email".
        public var name: String
        /// What the user will paste there, e.g. "the customer's email".
        public var description: String

        public init(name: String, description: String) {
            self.name = name
            self.description = description
        }
    }

    public var role: String
    public var context: String
    public var materials: [Material]
    public var task: String
    public var instructions: [String]
    public var constraints: [String]
    public var examples: [String]
    public var outputFormat: String

    enum CodingKeys: String, CodingKey {
        case role, context, materials, task, instructions, constraints, examples
        case outputFormat = "output_format"
    }

    /// Missing fields count as empty, because models without structured outputs often leave them out.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? ""
        context = try c.decodeIfPresent(String.self, forKey: .context) ?? ""
        materials = try c.decodeIfPresent([Material].self, forKey: .materials) ?? []
        task = try c.decodeIfPresent(String.self, forKey: .task) ?? ""
        instructions = try c.decodeIfPresent([String].self, forKey: .instructions) ?? []
        constraints = try c.decodeIfPresent([String].self, forKey: .constraints) ?? []
        examples = try c.decodeIfPresent([String].self, forKey: .examples) ?? []
        outputFormat = try c.decodeIfPresent(String.self, forKey: .outputFormat) ?? ""
    }

    public init(role: String = "", context: String = "", materials: [Material] = [], task: String,
                instructions: [String] = [], constraints: [String] = [], examples: [String] = [],
                outputFormat: String = "") {
        self.role = role
        self.context = context
        self.materials = materials
        self.task = task
        self.instructions = instructions
        self.constraints = constraints
        self.examples = examples
        self.outputFormat = outputFormat
    }

    // MARK: Rendering

    /// The prompt as XML sections, in the order Anthropic's guide suggests:
    /// role, background, reference material, then the request and its details.
    public func renderXML() -> String {
        var sections: [String] = []
        func add(_ tag: String, _ body: String) {
            let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            sections.append("<\(tag)>\n\(text)\n</\(tag)>")
        }
        func clean(_ items: [String]) -> [String] {
            items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }

        add("role", role)
        add("context", context)
        for material in materials {
            let tag = Self.tagName(material.name)
            let what = material.description.trimmingCharacters(in: .whitespacesAndNewlines)
            add(tag, "[Paste \(what.isEmpty ? tag.replacingOccurrences(of: "_", with: " ") : what) here]")
        }
        add("task", task)

        let steps = clean(instructions)
        add("instructions", steps.count == 1 ? steps[0]
            : steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        add("constraints", clean(constraints).map { "- \($0)" }.joined(separator: "\n"))

        let exampleItems = clean(examples)
        if !exampleItems.isEmpty {
            let inner = exampleItems.map { "<example>\n\($0)\n</example>" }.joined(separator: "\n")
            sections.append("<examples>\n\(inner)\n</examples>")
        }
        add("output_format", outputFormat)
        return sections.joined(separator: "\n\n")
    }

    /// Lowercase letters, digits and underscores only; never empty.
    static func tagName(_ raw: String) -> String {
        let lowered = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        var name = ""
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar), scalar.isASCII {
                name.unicodeScalars.append(scalar)
            } else if !name.hasSuffix("_") {
                name += "_"
            }
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if name.isEmpty || name.first!.isNumber { name = "material" + (name.isEmpty ? "" : "_" + name) }
        return name
    }

    // MARK: Checks

    public enum Problem: Equatable, Sendable {
        case emptyTask
        /// The model copied Burble's own instructions instead of the user's request.
        case leakedInstructions
    }

    /// Phrases that only appear in Burble's instructions to the model.
    static let instructionFingerprints = [
        "capable colleague", "rewrite the request", "keep every goal", "never answer, perform",
        "fill the fields", "spelling references", "leave a field empty",
    ]

    public func problem() -> Problem? {
        if task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .emptyTask }
        let all = ([role, context, task, outputFormat] + instructions + constraints + examples
                   + materials.flatMap { [$0.name, $0.description] }).joined(separator: " ").lowercased()
        if Self.instructionFingerprints.contains(where: { all.contains($0) }) { return .leakedInstructions }
        return nil
    }

    /// Drops parts small models tend to invent: a role the speaker never asked for,
    /// and paste-in placeholders for material the speaker never mentioned.
    public func groundedIn(transcript: String) -> StructuredPrompt {
        var copy = self
        let spoken = transcript.lowercased()
        let roleCues = ["act as", "acting as", "you are a", "you're a", "pretend", "role", "persona", "as an expert"]
        if !roleCues.contains(where: { spoken.contains($0) }) { copy.role = "" }
        copy.materials = materials.filter { material in
            let words = (material.name + " " + material.description).lowercased()
                .split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 4 }
            return words.contains(where: { spoken.contains($0) })
        }
        return copy
    }
}

/// Instructions and schema for turning a dictated request into a `StructuredPrompt`,
/// following Anthropic's Claude prompting best practices: clear, direct instructions,
/// the speaker's reasons kept with each instruction, positive phrasing, explicit action
/// verbs, reference material before the request, and nothing added.
public enum PromptStructurer {
    public static func instructions(preferredSpellings: [String]) -> String {
        var text = """
        You convert a dictated request into the parts of a clear, well-structured prompt for an AI model. \
        The dictation is in the user message inside <dictation> tags. It was spoken aloud, so it may ramble, \
        repeat itself, change direction or contain filler words.

        Fill each field only with what the speaker said:
        - task: one or two sentences stating the main goal, starting with an action verb such as "Build", "Write" or "Fix".
        - context: background the speaker gave, such as what the project is, who it is for and why it matters.
        - instructions: each specific requirement or step as its own item, in the speaker's words where possible, \
        phrased as what to do. When the speaker gave a reason, keep it in the same item, because the model works \
        better when it knows why.
        - constraints: limits such as deadlines, length, scope or things to avoid.
        - output_format: what the answer should look like (format, length, tone), only if the speaker said so.
        - examples: examples the speaker gave.
        - role: only if the speaker explicitly asked the model to act as someone.
        - materials: only things the speaker said they will paste or attach, such as an email, a file or some code. \
        Give each a short name like "email" and a short description.

        Keep every detail, name and number the speaker gave. Add nothing they didn't say: no invented facts, people, \
        roles, requirements or deadlines. When the speaker corrects themselves, keep only the final version. Leave a \
        field empty rather than guessing; most requests need only task, context and instructions. Do not answer or \
        carry out the request.
        """
        if !preferredSpellings.isEmpty {
            text += "\n\nSpelling references for names and terms that may appear in the dictation (not part of the request): "
                + preferredSpellings.joined(separator: ", ") + "."
        }
        return text
    }

    public static func userMessage(for transcript: String) -> String {
        "<dictation>\n\(transcript)\n</dictation>"
    }

    /// JSON schema for Claude's structured outputs (`output_config.format`).
    public static func jsonSchema() -> [String: Any] {
        let stringArray: [String: Any] = ["type": "array", "items": ["type": "string"]]
        let material: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": ["name", "description"],
            "properties": ["name": ["type": "string"], "description": ["type": "string"]],
        ]
        let properties: [String: Any] = [
            "role": ["type": "string"],
            "context": ["type": "string"],
            "materials": ["type": "array", "items": material],
            "task": ["type": "string"],
            "instructions": stringArray,
            "constraints": stringArray,
            "examples": stringArray,
            "output_format": ["type": "string"],
        ]
        return [
            "type": "object",
            "additionalProperties": false,
            "required": Array(properties.keys).sorted(),
            "properties": properties,
        ]
    }

    /// Decodes Claude's JSON reply.
    public static func decode(_ json: String) throws -> StructuredPrompt {
        try JSONDecoder().decode(StructuredPrompt.self, from: Data(json.utf8))
    }
}

// MARK: - Faithful vs. Enhanced

/// Two versions of a prompt from one model call: `faithful` uses only what the
/// speaker said; `enhanced` may add structure that makes a vague request actionable.
public struct PromptVariants: Codable, Equatable, Sendable {
    public var faithful: StructuredPrompt
    public var enhanced: StructuredPrompt
    /// True only when the enhanced version adds meaningful value.
    public var enhancementHelps: Bool
    /// A few words on what Enhanced adds, e.g. "Adds build steps and an output format".
    public var enhancementSummary: String

    enum CodingKeys: String, CodingKey {
        case faithful, enhanced
        case enhancementHelps = "enhancement_helps"
        case enhancementSummary = "enhancement_summary"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        faithful = try c.decode(StructuredPrompt.self, forKey: .faithful)
        enhanced = try c.decodeIfPresent(StructuredPrompt.self, forKey: .enhanced) ?? faithful
        enhancementHelps = try c.decodeIfPresent(Bool.self, forKey: .enhancementHelps) ?? false
        enhancementSummary = try c.decodeIfPresent(String.self, forKey: .enhancementSummary) ?? ""
    }

    public init(faithful: StructuredPrompt, enhanced: StructuredPrompt,
                enhancementHelps: Bool, enhancementSummary: String) {
        self.faithful = faithful
        self.enhanced = enhanced
        self.enhancementHelps = enhancementHelps
        self.enhancementSummary = enhancementSummary
    }

    /// What to offer the user after grounding and checks.
    public struct Offer: Equatable, Sendable {
        public var faithfulXML: String
        /// Nil when there's nothing worth choosing between.
        public var enhancedXML: String?
        public var summary: String
    }

    /// Grounds both versions in the transcript and decides whether Enhanced is worth offering.
    /// Returns nil when even the faithful version is unusable.
    public func offer(for transcript: String) -> Offer? {
        let faithfulPrompt = faithful.groundedIn(transcript: transcript)
        guard faithfulPrompt.problem() == nil else { return nil }
        let faithfulXML = faithfulPrompt.renderXML()

        // Enhanced may suggest a role, but not paste-in material the speaker never mentioned.
        var enhancedPrompt = enhanced
        enhancedPrompt.materials = enhanced.groundedIn(transcript: transcript).materials
        let enhancedXML = enhancedPrompt.renderXML()

        let worthOffering = enhancementHelps
            && enhancedPrompt.problem() == nil
            && enhancedXML != faithfulXML
        let summary = enhancementSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        return Offer(faithfulXML: faithfulXML,
                     enhancedXML: worthOffering ? enhancedXML : nil,
                     summary: summary.isEmpty ? "More structure for a vague request" : summary)
    }
}

extension PromptStructurer {
    public static func variantsInstructions(preferredSpellings: [String]) -> String {
        instructions(preferredSpellings: preferredSpellings) + """


        Return two versions of the prompt:
        - faithful: follows every rule above exactly, using only what the speaker said.
        - enhanced: the same request improved for an AI model. Keep everything the speaker said and never \
        contradict it. You may add what a vague request is missing so the model can act on it well: steps for \
        approaching the task, a sensible output_format, a fitting role, and constraints implied by what was said. \
        Phrase additions as instructions, not as facts about the speaker.
        - enhancement_helps: true only when the request is vague or underspecified and enhanced adds meaningful \
        value. When the speaker already gave a clear, detailed request, set it to false and make enhanced the \
        same as faithful.
        - enhancement_summary: at most eight words on what enhanced adds, such as "Adds build steps and an output format".
        """
    }

    /// JSON schema for `PromptVariants`.
    public static func variantsJSONSchema() -> [String: Any] {
        let prompt = jsonSchema()
        let properties: [String: Any] = [
            "faithful": prompt,
            "enhanced": prompt,
            "enhancement_helps": ["type": "boolean"],
            "enhancement_summary": ["type": "string"],
        ]
        return [
            "type": "object",
            "additionalProperties": false,
            "required": Array(properties.keys).sorted(),
            "properties": properties,
        ]
    }

    public static func decodeVariants(_ json: String) throws -> PromptVariants {
        try JSONDecoder().decode(PromptVariants.self, from: Data(json.utf8))
    }

    // MARK: Models without native structured outputs (Copilot, local servers)

    /// Asks for the reply as one JSON object matching `schema`, nothing else.
    public static func jsonReplyInstruction(schema: [String: Any]) -> String {
        let schemaText = (try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return "\n\nReply with only one JSON object that matches this JSON schema, with every field present "
            + "(use \"\" or [] for empty ones). Write no other text and no code fences.\nSchema: " + schemaText
    }

    public static func jsonInstructions(preferredSpellings: [String]) -> String {
        instructions(preferredSpellings: preferredSpellings) + jsonReplyInstruction(schema: jsonSchema())
    }

    public static func variantsJSONInstructions(preferredSpellings: [String]) -> String {
        variantsInstructions(preferredSpellings: preferredSpellings) + jsonReplyInstruction(schema: variantsJSONSchema())
    }
}
