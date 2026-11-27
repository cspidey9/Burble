import Foundation

/// Where WhisperKit keeps downloaded models, and how to measure or remove them.
/// WhisperKit's default location is ~/Documents/huggingface/models/argmaxinc/whisperkit-coreml/<model>.
enum ModelStorage {
    static var modelsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("huggingface/models/argmaxinc/whisperkit-coreml", isDirectory: true)
    }

    static func folder(for model: String) -> URL? {
        let url = modelsFolder.appendingPathComponent(model, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return url
    }

    /// Total size of the model's files, or nil if it isn't downloaded.
    static func sizeOnDisk(of model: String) -> Int64? {
        guard let folder = folder(for: model),
              let files = FileManager.default.enumerator(at: folder,
                                                         includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else {
            return nil
        }
        var total: Int64 = 0
        for case let url as URL in files {
            let size = (try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0
            total += Int64(size)
        }
        return total
    }

    /// Deletes the model's folder. Does nothing if it isn't downloaded.
    static func remove(_ model: String) throws {
        guard !model.isEmpty, !model.contains("/"), let folder = folder(for: model) else { return }
        try FileManager.default.removeItem(at: folder)
    }
}
