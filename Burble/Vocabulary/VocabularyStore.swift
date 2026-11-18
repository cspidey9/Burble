import Foundation
import Observation
import BurbleCore

/// Persists the word memory as JSON in ~/Library/Application Support/Burble/.
@Observable
final class VocabularyStore {
    var vocabulary: Vocabulary { didSet { save() } }

    @ObservationIgnored private let fileURL: URL

    init(fileURL: URL = VocabularyStore.defaultFileURL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode(Vocabulary.self, from: data) {
            vocabulary = saved
        } else {
            vocabulary = Vocabulary()
        }
    }

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Burble", isDirectory: true)
            .appendingPathComponent("vocabulary.json")
    }

    func addTerm(_ raw: String) {
        let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty,
              !vocabulary.terms.contains(where: { $0.caseInsensitiveCompare(term) == .orderedSame }) else { return }
        vocabulary.terms.append(term)
    }

    func addRule(heard: String, written: String) {
        let heard = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        let written = written.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heard.isEmpty, !written.isEmpty else { return }
        vocabulary.rules.append(ReplacementRule(heard: heard, written: written))
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(vocabulary).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Burble: failed to save vocabulary: \(error)")
        }
    }
}
