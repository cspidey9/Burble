import Foundation

/// Pulls a JSON object out of a model's text reply, which may wrap it in a code
/// fence or add words around it (models without native structured outputs do this).
public enum JSONExtractor {
    /// The first complete top-level `{…}` object, as text.
    public static func firstObjectText(in text: String) -> String? {
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            if characters[index] == "{", let end = matchingBrace(in: characters, from: index) {
                let candidate = String(characters[index...end])
                if (try? JSONSerialization.jsonObject(with: Data(candidate.utf8))) is [String: Any] {
                    return candidate
                }
            }
            index += 1
        }
        return nil
    }

    public static func firstObject(in text: String) -> [String: Any]? {
        firstObjectText(in: text).flatMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }

    public static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        guard let json = firstObjectText(in: text) else { throw ExtractionError.noJSON }
        return try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    public enum ExtractionError: Error, LocalizedError, Equatable {
        case noJSON
        public var errorDescription: String? { "The AI's reply didn't contain the expected JSON." }
    }

    /// Index of the `}` closing the `{` at `start`, skipping braces inside strings.
    private static func matchingBrace(in characters: [Character], from start: Int) -> Int? {
        var depth = 0
        var inString = false
        var escaped = false
        for i in start..<characters.count {
            let c = characters[i]
            if inString {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { inString = false }
                continue
            }
            switch c {
            case "\"": inString = true
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return i }
            default: break
            }
        }
        return nil
    }
}
