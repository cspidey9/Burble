import Foundation
import Observation
import BurbleCore

/// The Build history, saved as JSON in ~/Library/Application Support/Burble/.
@MainActor
@Observable
final class BuildHistoryStore {
    private(set) var records: [BuildRecord] = []
    @ObservationIgnored private let fileURL: URL

    init(fileURL: URL = BuildHistoryStore.defaultFileURL) {
        self.fileURL = fileURL
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? decoder.decode([BuildRecord].self, from: data) {
            records = BuildHistory.markingInterrupted(saved)
            if records != saved { save() }
        }
    }

    nonisolated static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Burble", isDirectory: true)
            .appendingPathComponent("build-history.json")
    }

    var running: BuildRecord? { records.first { $0.status == .running } }
    var latest: BuildRecord? { records.first }

    func record(id: UUID) -> BuildRecord? { records.first { $0.id == id } }

    func upsert(_ record: BuildRecord) {
        records = BuildHistory.upserting(record, into: records)
        save()
    }

    func update(id: UUID, _ change: (inout BuildRecord) -> Void) {
        guard var record = record(id: id) else { return }
        change(&record)
        upsert(record)
    }

    /// Removes finished builds; a running one stays.
    func clearFinished() {
        records = records.filter { $0.status == .running }
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(records).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Burble: failed to save build history: \(error)")
        }
    }
}
