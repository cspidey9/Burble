import Foundation

/// A "heard X → write Y" rule, e.g. "burble app" → "Burble".
public struct ReplacementRule: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var heard: String
    public var written: String

    public init(id: UUID = UUID(), heard: String, written: String) {
        self.id = id
        self.heard = heard
        self.written = written
    }
}

/// The user's saved word memory.
public struct Vocabulary: Codable, Equatable, Sendable {
    /// Names, jargon and acronyms spelled exactly as they should appear.
    public var terms: [String]
    public var rules: [ReplacementRule]

    public init(terms: [String] = [], rules: [ReplacementRule] = []) {
        self.terms = terms
        self.rules = rules
    }

    /// Every spelling the user cares about: dictionary terms plus the output
    /// side of each replacement rule, trimmed and de-duplicated (case-insensitive),
    /// in their original order.
    public var preferredSpellings: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in terms + rules.map(\.written) {
            let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty else { continue }
            if seen.insert(term.lowercased()).inserted {
                result.append(term)
            }
        }
        return result
    }
}

/// Applies the vocabulary to a raw transcript.
public enum VocabularyProcessor {
    /// 1. Replacement rules (longest "heard" phrase first).
    /// 2. Casing fix-up: a dictionary term heard in the wrong case
    ///    ("kubernetes") is rewritten in the saved spelling ("Kubernetes").
    public static func process(_ text: String, vocabulary: Vocabulary) -> String {
        var result = applyRules(vocabulary.rules, to: text)
        for term in vocabulary.preferredSpellings {
            result = replaceWholePhrase(term, with: term, in: result)
        }
        return result
    }

    public static func applyRules(_ rules: [ReplacementRule], to text: String) -> String {
        var result = text
        let ordered = rules.sorted { $0.heard.count > $1.heard.count }
        for rule in ordered {
            result = replaceWholePhrase(rule.heard, with: rule.written, in: result)
        }
        return result
    }

    /// Case-insensitive, whole-word replacement. Whitespace inside the phrase
    /// matches any run of whitespace, so "burble  app" still matches "burble app".
    static func replaceWholePhrase(_ phrase: String, with replacement: String, in text: String) -> String {
        let words = phrase.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return text }
        let body = words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "\\s+")
        let pattern = "(?<![\\p{L}\\p{N}])" + body + "(?![\\p{L}\\p{N}])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        let template = NSRegularExpression.escapedTemplate(for: replacement)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}

/// Builds the Whisper "prompt" that nudges recognition toward the user's words.
public enum PromptBuilder {
    /// Whisper reads at most ~224 prompt tokens; ~600 characters stays well inside that.
    public static let defaultMaxCharacters = 600

    public static func whisperPrompt(for vocabulary: Vocabulary,
                                     maxCharacters: Int = defaultMaxCharacters) -> String? {
        // Just the words, no label: Whisper sometimes repeats its prompt back, and a
        // label like "Glossary:" would then show up in the user's text.
        var prompt = ""
        for term in vocabulary.preferredSpellings {
            let piece = prompt.isEmpty ? term : ", " + term
            if prompt.count + piece.count + 1 > maxCharacters { break }
            prompt += piece
        }
        guard !prompt.isEmpty else { return nil }
        return prompt + "."
    }
}
