import Foundation

/// Adjusts dictated text to fit where it's being inserted: lowercase mid-sentence,
/// capitalized at a sentence start, no trailing period when the sentence continues,
/// and sensible spaces on either side.
public enum ContextualFormatter {
    /// - Parameters:
    ///   - text: the dictated text, as transcribed (and possibly cleaned up).
    ///   - before: the text before the cursor or selection (only the end matters).
    ///   - after: the text after the cursor or selection (only the start matters).
    ///   - preserve: spellings to keep exactly, e.g. the user's dictionary terms.
    ///   - trailingSpaceAtEnd: add a space when inserting at the very end of the text.
    public static func adjust(_ text: String, before: String, after: String,
                              preserve: [String] = [], trailingSpaceAtEnd: Bool = true) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return text }

        // 1. Capitalization from what comes before.
        switch position(before: before) {
        case .sentenceStart:
            result = capitalizingFirstLetter(result)
        case .midSentence:
            result = lowercasingFirstWord(result, preserve: preserve)
        }

        // 2. Trailing punctuation from what comes after (on the same line).
        if let next = nextCharacterOnLine(after) {
            if next.isLetter || next.isNumber {
                result = removingFinalPeriod(result)
            } else if ".,;:!?".contains(next) {
                while let last = result.last, ".,;:!?".contains(last) { result.removeLast() }
            } else if ")]}".contains(next) {
                result = removingFinalPeriod(result)   // "(maybe)" rather than "(maybe.)"
            }
        }

        // 3. Spaces on either side.
        if let last = before.last, !last.isWhitespace, !"([{“\"‘'/-".contains(last),
           let first = result.first, !",.;:!?)]}”’".contains(first) {
            result = " " + result
        }
        if let first = after.first {
            if first.isLetter || first.isNumber || "([{“".contains(first) { result += " " }
        } else if trailingSpaceAtEnd {
            result += " "
        }
        return result
    }

    /// When the surrounding text can't be read: a dictation of one to three words is
    /// almost always an edit inside a sentence, so drop the capital and the trailing
    /// period. Returns nil when the rule doesn't apply (longer text, or ending in ? or !).
    public static func shortPhraseFallback(_ text: String, preserve: [String] = [], maxWords: Int = 3) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty, words.count <= maxWords else { return nil }
        guard let last = trimmed.last, last != "?", last != "!" else { return nil }
        return removingFinalPeriod(lowercasingFirstWord(trimmed, preserve: preserve))
    }

    enum Position { case sentenceStart, midSentence }

    static func position(before: String) -> Position {
        // Look back past spaces and opening quotes/brackets.
        var index = before.endIndex
        while index > before.startIndex {
            let previous = before.index(before: index)
            let character = before[previous]
            if character.isNewline { return .sentenceStart }
            if character == " " || character == "\t" || "([{“\"‘'".contains(character) {
                index = previous
                continue
            }
            // Sentence ends and list bullets start a new sentence.
            return ".!?•*-–—".contains(character) ? .sentenceStart : .midSentence
        }
        return .sentenceStart // nothing before: start of the field
    }

    /// The first non-space character after the cursor, or nil at a line or text end.
    static func nextCharacterOnLine(_ after: String) -> Character? {
        for character in after {
            if character.isNewline { return nil }
            if character == " " || character == "\t" { continue }
            return character
        }
        return nil
    }

    static func capitalizingFirstLetter(_ text: String) -> String {
        guard let index = text.firstIndex(where: { $0.isLetter }) else { return text }
        return text.replacingCharacters(in: index...index, with: String(text[index]).uppercased())
    }

    static func lowercasingFirstWord(_ text: String, preserve: [String]) -> String {
        guard let start = text.firstIndex(where: { $0.isLetter }) else { return text }
        let end = text[start...].firstIndex(where: { !($0.isLetter || $0 == "'" || $0 == "’") }) ?? text.endIndex
        let word = String(text[start..<end])
        guard let first = word.first, first.isUppercase else { return text }

        let keep = word == "I"
            || word.hasPrefix("I'") || word.hasPrefix("I’")                // I'm, I'll
            || (word.count > 1 && word == word.uppercased())                 // API, NASA
            || word.dropFirst().contains(where: { $0.isUppercase })          // iPhone, McKenzie
            || preserve.contains(where: { $0 == word || $0.hasPrefix(word + " ") })
        guard !keep else { return text }
        return text.replacingCharacters(in: start...start, with: String(first).lowercased())
    }

    static func removingFinalPeriod(_ text: String) -> String {
        guard text.hasSuffix("."), !text.hasSuffix("..") else { return text }
        return String(text.dropLast())
    }
}
