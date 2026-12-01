import CoreML
import Foundation
import WhisperKit

/// On-device speech-to-text with WhisperKit (Core ML, runs on the Neural Engine).
/// The model is downloaded from Hugging Face on first launch and cached.
actor WhisperKitEngine {
    enum EngineError: LocalizedError {
        case notLoaded
        var errorDescription: String? { "The speech model is not loaded yet." }
    }

    let modelName: String
    private var pipe: WhisperKit?

    init(modelName: String) {
        self.modelName = modelName
    }

    func load() async throws {
        let config = WhisperKitConfig(model: modelName, verbose: false, prewarm: true, load: true, download: true)
        if Self.isIntelMac {
            // Intel Macs have no Neural Engine: run the model on the CPU and GPU.
            config.computeOptions = ModelComputeOptions(melCompute: .cpuAndGPU,
                                                        audioEncoderCompute: .cpuAndGPU,
                                                        textDecoderCompute: .cpuAndGPU,
                                                        prefillCompute: .cpuOnly)
        }
        pipe = try await WhisperKit(config)
    }

    /// True when running natively on an Intel processor.
    static var isIntelMac: Bool {
        #if arch(x86_64)
        return true
        #else
        return false
        #endif
    }

    /// Releases the model from memory.
    func unload() {
        pipe = nil
    }

    /// - Parameters:
    ///   - samples: 16 kHz mono Float32 audio.
    ///   - prompt: optional glossary text that biases recognition toward the user's words.
    func transcribe(_ samples: [Float], prompt: String?) async throws -> String {
        guard let pipe else { throw EngineError.notLoaded }

        var options = DecodingOptions()
        options.task = .transcribe
        options.language = "en"
        options.detectLanguage = false
        options.temperature = 0
        options.usePrefillPrompt = true
        options.skipSpecialTokens = true
        options.withoutTimestamps = true

        if let prompt, let tokenizer = pipe.tokenizer {
            options.promptTokens = tokenizer.encode(text: " " + prompt)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        }

        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        return results.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
