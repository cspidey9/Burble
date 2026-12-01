import AVFoundation
import Foundation
import Speech

/// A speech-to-text engine: WhisperKit or Apple Speech.
protocol SpeechEngine: AnyObject, Sendable {
    func load() async throws
    /// - Parameters:
    ///   - samples: 16 kHz mono Float32 audio.
    ///   - prompt: optional glossary ("Term, Term.") that biases recognition toward the user's words.
    func transcribe(_ samples: [Float], prompt: String?) async throws -> String
}

extension WhisperKitEngine: SpeechEngine {}

/// Apple's speech recognizer. Used on Intel Macs, where WhisperKit crashes.
/// Runs on-device when the Mac supports it; otherwise Apple processes the audio on its servers.
actor AppleSpeechEngine: SpeechEngine {
    enum EngineError: LocalizedError {
        case notAuthorized
        case unavailable
        case audioFormat
        case timedOut

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return "Speech Recognition isn't allowed. Turn it on in System Settings › Privacy & Security › Speech Recognition."
            case .unavailable:
                return "Apple's speech recognizer isn't available right now. Check your internet connection."
            case .audioFormat:
                return "Couldn't prepare the audio for Apple Speech."
            case .timedOut:
                return "Apple Speech didn't respond in time. Check your internet connection and try again."
            }
        }
    }

    static let locale = Locale(identifier: "en-US")
    private var recognizer: SFSpeechRecognizer?

    /// Whether this Mac can recognize speech without sending audio to Apple.
    nonisolated static var supportsOnDevice: Bool {
        SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false
    }

    func load() async throws {
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { throw EngineError.notAuthorized }
        guard let recognizer = SFSpeechRecognizer(locale: Self.locale) else { throw EngineError.unavailable }
        self.recognizer = recognizer
    }

    func transcribe(_ samples: [Float], prompt: String?) async throws -> String {
        guard let recognizer else { throw EngineError.unavailable }
        guard recognizer.isAvailable else { throw EngineError.unavailable }
        guard !samples.isEmpty,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData else { throw EngineError.audioFormat }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            channel[0].update(from: source.baseAddress!, count: samples.count)
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        if let prompt { request.contextualStrings = Self.terms(fromPrompt: prompt) }
        request.append(buffer)
        request.endAudio()

        let once = ResumeOnce()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    once.run { continuation.resume(returning: result.bestTranscription.formattedString) }
                } else if let error {
                    // "No speech detected" is an empty transcript, not a failure.
                    let nsError = error as NSError
                    if nsError.domain == "kAFAssistantErrorDomain", [1110, 203].contains(nsError.code) {
                        once.run { continuation.resume(returning: "") }
                    } else {
                        once.run { continuation.resume(throwing: error) }
                    }
                }
            }
            // Never leave a dictation stuck on "Transcribing" (e.g. offline with server recognition).
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
                once.run {
                    task.cancel()
                    continuation.resume(throwing: EngineError.timedOut)
                }
            }
        }
    }

    /// "Spaidal, Burble." → ["Spaidal", "Burble"]
    static func terms(fromPrompt prompt: String) -> [String] {
        let trimmed = prompt.trimmingCharacters(in: CharacterSet(charactersIn: ". \n"))
        return trimmed.components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// Makes sure a continuation is resumed only once, from any thread.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { body() }
    }
}
