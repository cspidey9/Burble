import AppKit
import UniformTypeIdentifiers
import Observation
import UserNotifications
import BurbleCore

/// Owns every service and runs the dictation pipeline:
/// hotkey → record → transcribe → vocabulary → (cleanup) → paste.
@MainActor
@Observable
final class AppController {
    static let shared = AppController()

    let preferences = Preferences()
    let vocabularyStore = VocabularyStore()

    private(set) var statusModel = StatusModel()
    private(set) var lastTranscript: String?
    private(set) var permissions = Permissions.snapshot()
    private(set) var hotkeyActive = false
    /// Non-fatal note about the last cleanup attempt (e.g. "no API key"), shown in Settings.
    private(set) var cleanupNotice: String?

    enum ModelState: Equatable {
        case loading(String)
        case ready(String, loadedAt: Date, bytesOnDisk: Int64?)
        case notInstalled(String)
        case failed(String, message: String)

        var modelName: String {
            switch self {
            case let .loading(name), let .ready(name, _, _), let .notInstalled(name), let .failed(name, _): return name
            }
        }
    }
    /// Speech model status, shown in Settings › General.
    private(set) var modelState: ModelState = .loading(Preferences.defaultWhisperModel)
    /// When permissions were last checked, shown in Settings › Permissions.
    private(set) var permissionsCheckedAt: Date?

    /// What happened on the most recent dictation, shown in the menu for troubleshooting.
    struct DictationAttempt: Equatable {
        enum Outcome: Equatable {
            case pasted
            case silence
            case noWords
            case cancelled
            case failed(String)
        }
        var date: Date
        var audioSeconds: Double
        var heard: String?
        var retriedWithoutGlossary = false
        var outcome: Outcome

        var summary: String {
            let secs = String(format: "%.1f s", audioSeconds)
            switch outcome {
            case .pasted: return "Pasted · \(secs) of audio"
            case .silence: return "No speech heard · \(secs) of audio"
            case .noWords: return "No words recognized · \(secs) of audio"
            case .cancelled: return "Cancelled · \(secs) of audio"
            case let .failed(message): return "Failed: \(message)"
            }
        }
    }
    private(set) var lastAttempt: DictationAttempt?
    /// The last recording, kept in memory only so it can be saved for troubleshooting.
    @ObservationIgnored private var lastSamples: [Float] = []
    private(set) var hasLastRecording = false

    var status: DictationStatus { statusModel.status }

    @ObservationIgnored private let hotkeyMonitor = HotkeyMonitor()
    @ObservationIgnored private let recorder = AudioRecorder()
    @ObservationIgnored private let meetingDetector = MeetingDetector()
    @ObservationIgnored private let hud = RecordingHUD()
    @ObservationIgnored private var engine: WhisperKitEngine?
    @ObservationIgnored private var permissionTimer: Timer?
    @ObservationIgnored private var started = false
    /// Bumped whenever a dictation is cancelled, so an in-flight transcription
    /// knows its result is no longer wanted.
    @ObservationIgnored private var pipelineGeneration = 0

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true

        statusModel.isEnabled = preferences.isEnabled
        hotkeyMonitor.trigger = preferences.hotkeyTrigger
        hotkeyMonitor.customCombo = preferences.customCombo
        hotkeyMonitor.onAction = { [weak self] action in self?.handle(action) }
        hud.model.onCancel = { [weak self] in self?.cancelDictation() }
        recorder.onLevel = { [weak self] level in
            MainActor.assumeIsolated { self?.hud.model.level = level }
        }

        meetingDetector.watchedApps = preferences.watchedApps
        meetingDetector.onChange = { [weak self] app in self?.meetingChanged(app) }
        meetingDetector.start()

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        Task {
            _ = await Permissions.requestMicrophone()
            refreshPermissions()
        }
        startHotkeyWhenPermitted()
        if preferences.autoLoadModel {
            loadModel()
        } else {
            markNoModel(preferences.whisperModel)
        }
    }

    /// Re-applies settings that services hold a copy of. Called from Settings.
    func applyPreferences() {
        if hotkeyMonitor.trigger != preferences.hotkeyTrigger {
            hotkeyMonitor.trigger = preferences.hotkeyTrigger
        }
        if hotkeyMonitor.customCombo != preferences.customCombo {
            hotkeyMonitor.customCombo = preferences.customCombo
        }
        if meetingDetector.watchedApps != preferences.watchedApps {
            meetingDetector.watchedApps = preferences.watchedApps
        }
    }

    func loadModel() {
        let name = preferences.whisperModel
        preferences.autoLoadModel = true
        statusModel.modelReady = false
        statusModel.lastError = nil
        modelState = .loading(name)
        let engine = WhisperKitEngine(modelName: name)
        self.engine = engine
        Task {
            do {
                try await engine.load()
                guard self.engine === engine else { return } // superseded by a newer load
                statusModel.modelReady = true
                modelState = .ready(name, loadedAt: Date(), bytesOnDisk: ModelStorage.sizeOnDisk(of: name))
            } catch {
                guard self.engine === engine else { return }
                statusModel.lastError = "Speech model failed to load: \(error.localizedDescription)"
                modelState = .failed(name, message: error.localizedDescription)
            }
        }
    }

    /// Unloads the speech model and deletes its download. Dictation is off until a model is downloaded again.
    func removeModel() {
        let name = modelState.modelName
        if let engine { Task { await engine.unload() } }
        engine = nil
        abortRecording()
        do {
            try ModelStorage.remove(name)
        } catch {
            modelState = .failed(name, message: "Couldn't delete the model files: \(error.localizedDescription)")
            return
        }
        preferences.autoLoadModel = false
        markNoModel(name)
    }

    private func markNoModel(_ name: String) {
        statusModel.modelReady = false
        statusModel.lastError = "No speech model. Download one in Settings › General."
        modelState = .notInstalled(name)
    }

    func refreshPermissions() {
        permissions = Permissions.snapshot()
        permissionsCheckedAt = Date()
    }

    private func startHotkeyWhenPermitted() {
        if hotkeyMonitor.start() {
            hotkeyActive = true
            return
        }
        Permissions.promptAccessibility()
        Permissions.requestInputMonitoring()
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshPermissions()
                if self.hotkeyMonitor.start() {
                    self.hotkeyActive = true
                    self.permissionTimer?.invalidate()
                    self.permissionTimer = nil
                }
            }
        }
    }

    /// How the dictation key is described in the menu ("Right Option (⌥)", "⌃⌥Space").
    var hotkeyDisplayName: String {
        guard preferences.hotkeyTrigger == .custom else { return preferences.hotkeyTrigger.label }
        guard let combo = preferences.customCombo, combo.validation == .valid else { return "your shortcut (not set)" }
        return combo.displayString
    }

    /// Shows or hides the Dock icon to match the setting.
    func applyDockVisibility() {
        NSApplication.shared.setActivationPolicy(preferences.showInDock ? .regular : .accessory)
        // Hiding the Dock icon can push the Settings window behind other apps; bring it back.
        NSApplication.shared.activate()
    }

    /// Opens (or focuses) the Settings window, e.g. when the Dock icon is clicked.
    func openSettingsWindow() {
        NSApplication.shared.activate()
        NSApplication.shared.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    /// Stops the hotkey from firing, e.g. while a new shortcut is being recorded.
    func setHotkeyPaused(_ paused: Bool) {
        if paused { abortRecording() }
        hotkeyMonitor.isPaused = paused
    }

    // MARK: - Menu actions

    func setEnabled(_ enabled: Bool) {
        preferences.isEnabled = enabled
        statusModel.isEnabled = enabled
        if !enabled { abortRecording() }
    }

    var meetingOverride: Bool { statusModel.meetingOverride }

    func setMeetingOverride(_ on: Bool) {
        statusModel.setMeetingOverride(on)
    }

    func pasteLastTranscript() {
        guard let text = lastTranscript else { return }
        // Let the menu close and focus return to the previous app first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            TextInserter.insert(text)
        }
    }

    /// Apps capturing audio right now. Shown in Settings to help find bundle IDs.
    func currentAudioInputApps() -> [String] {
        MeetingDetector.audioClientProcesses()
            .filter(\.isRunningInput)
            .map(\.bundleID)
    }

    /// The ✕ on the recording HUD: stop now and paste nothing.
    func cancelDictation() {
        switch statusModel.phase {
        case .idle:
            hud.hide() // dismiss a message
            return
        case .recording:
            abortRecording()
        case .transcribing, .cleaning:
            pipelineGeneration += 1
            statusModel.phase = .idle
            hud.hide()
            hotkeyMonitor.resetGesture()
        }
    }

    // MARK: - Pipeline

    private func handle(_ action: HotkeyAction) {
        switch action {
        case .startRecording: beginRecording()
        case .lockedOn: if statusModel.phase == .recording { hud.model.mode = .locked }
        case .cancelRecording: abortRecording()
        case .stopAndTranscribe: finishRecording()
        }
    }

    private func beginRecording() {
        guard statusModel.canStartDictation else { return }
        do {
            try recorder.start()
        } catch {
            statusModel.lastError = "Microphone: \(error.localizedDescription)"
            return
        }
        statusModel.lastError = nil
        statusModel.phase = .recording
        playCue(preferences.startSound)
        hud.show(mode: .recording)
    }

    private func abortRecording() {
        hotkeyMonitor.resetGesture()
        guard statusModel.phase == .recording else { return }
        _ = recorder.stop()
        statusModel.phase = .idle
        hud.hide()
    }

    private func finishRecording() {
        guard statusModel.phase == .recording else { return }
        let samples = recorder.stop()
        playCue(preferences.stopSound)
        lastSamples = samples
        hasLastRecording = !samples.isEmpty
        let seconds = AudioAnalysis.duration(of: samples)

        guard let engine else {
            statusModel.phase = .idle
            hud.hide()
            return
        }
        guard !AudioAnalysis.isLikelySilence(samples) else {
            statusModel.phase = .idle
            lastAttempt = DictationAttempt(date: Date(), audioSeconds: seconds, outcome: .silence)
            // Very short presses are usually accidental; only explain longer ones.
            if seconds >= 0.5 { hud.flash("No speech heard", symbol: "mic.slash.fill") } else { hud.hide() }
            return
        }

        statusModel.phase = .transcribing
        hud.model.mode = .processing

        let vocabulary = vocabularyStore.vocabulary
        let prompt = PromptBuilder.whisperPrompt(for: vocabulary)
        let provider = makeCleanupProvider()
        let generation = pipelineGeneration

        Task {
            // A cancelled run must not touch state: a new dictation may already be under way.
            var isCurrent: Bool { self.pipelineGeneration == generation }
            var attempt = DictationAttempt(date: Date(), audioSeconds: seconds, outcome: .noWords)
            defer {
                if isCurrent {
                    self.statusModel.phase = .idle
                    self.lastAttempt = attempt
                    if attempt.outcome == .noWords {
                        self.hud.flash("No words recognized")
                    } else if case .failed = attempt.outcome {
                        self.hud.flash("Transcription failed")
                    } else {
                        self.hud.hide()
                    }
                }
            }
            func cleaned(_ raw: String) -> String {
                TranscriptFilter.clean(TranscriptFilter.removePromptEcho(raw, prompt: prompt))
            }
            do {
                var raw = try await engine.transcribe(samples, prompt: prompt)
                guard isCurrent else { return }
                NSLog("Burble: transcript (glossary: \(prompt != nil)): \(raw)")
                // The glossary prompt occasionally makes Whisper return nothing; retry without it.
                if cleaned(raw).isEmpty, prompt != nil {
                    raw = try await engine.transcribe(samples, prompt: nil)
                    guard isCurrent else { return }
                    attempt.retriedWithoutGlossary = true
                    NSLog("Burble: transcript (retry, no glossary): \(raw)")
                }
                attempt.heard = raw
                var text = VocabularyProcessor.process(cleaned(raw), vocabulary: vocabulary)
                guard !text.isEmpty else { return }

                if let provider {
                    self.statusModel.phase = .cleaning
                    text = await self.clean(text, with: provider, vocabulary: vocabulary)
                    guard isCurrent else { return }
                }
                if self.preferences.addTrailingSpace { text += " " }

                self.lastTranscript = text
                self.statusModel.lastError = nil
                attempt.outcome = .pasted
                TextInserter.insert(text)
            } catch {
                attempt.outcome = .failed(error.localizedDescription)
                if isCurrent {
                    self.statusModel.lastError = "Transcription failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Saves the last recording as a WAV file the user picks, for troubleshooting.
    func saveLastRecording() {
        guard !lastSamples.isEmpty else { return }
        let samples = lastSamples
        NSApplication.shared.activate()
        let panel = NSSavePanel()
        panel.title = "Save Last Recording"
        panel.nameFieldStringValue = "burble-last-recording.wav"
        panel.allowedContentTypes = [.wav]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try WAVEncoder.encode(samples).write(to: url, options: .atomic)
        } catch {
            statusModel.lastError = "Couldn't save recording: \(error.localizedDescription)"
        }
    }

    private func makeCleanupProvider() -> CleanupProvider? {
        switch preferences.cleanupMode {
        case .off:
            cleanupNotice = nil
            return nil
        case .local:
            guard AppleFoundationCleanup.isAvailable else {
                cleanupNotice = AppleFoundationCleanup.unavailableReason
                return nil
            }
            cleanupNotice = nil
            return AppleFoundationCleanup()
        case .claude:
            guard let key = KeychainStore.anthropicAPIKey, !key.isEmpty else {
                cleanupNotice = "Add your Anthropic API key to use Claude cleanup."
                return nil
            }
            cleanupNotice = nil
            return ClaudeCleanup(apiKey: key, model: preferences.claudeModel)
        }
    }

    /// Runs cleanup with a time limit. Any failure pastes the uncleaned text
    /// instead, so dictation never gets lost.
    private func clean(_ text: String, with provider: CleanupProvider, vocabulary: Vocabulary) async -> String {
        let spellings = vocabulary.preferredSpellings
        do {
            let output = try await withTimeout(seconds: 6) {
                try await provider.clean(text, preferredSpellings: spellings)
            }
            return CleanupPrompt.sanitize(output: output, original: text)
        } catch {
            cleanupNotice = "Cleanup skipped: \(error.localizedDescription)"
            return text
        }
    }

    // MARK: - Meetings

    private func meetingChanged(_ app: WatchedApp?) {
        let wasPaused = statusModel.isPausedForMeeting
        statusModel.meetingChanged(to: app?.name)
        guard statusModel.isPausedForMeeting, !wasPaused, let app else { return }
        abortRecording()
        notify(title: "Burble paused", body: "\(app.name) is in a call. Dictation will resume when it ends.")
    }

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: "burble.meeting", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func playCue(_ sound: DictationSound) {
        guard preferences.playSounds else { return }
        SoundPlayer.play(sound, volume: preferences.soundVolume)
    }
}
