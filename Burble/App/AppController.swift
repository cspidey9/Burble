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
    let buildHistory = BuildHistoryStore()

    /// Which Settings tab is showing; set before opening Settings to jump to a tab.
    var settingsTab: SettingsTab = .general
    /// Which view of the Build tab is showing.
    var buildPane: BuildPane = .history

    private(set) var statusModel = StatusModel()
    private(set) var lastTranscript: String?
    private(set) var permissions = Permissions.snapshot()
    private(set) var hotkeyActive = false
    /// Non-fatal note about the last cleanup attempt (e.g. "no API key"), shown in Settings.
    private(set) var cleanupNotice: String?
    /// Non-fatal note about the last prompt-mode attempt, shown in Settings.
    private(set) var promptNotice: String?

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
            /// Prompt mode in Figma: handed to FigmaClaud instead of pasted.
            case sentToFigma
        }
        var date: Date
        var audioSeconds: Double
        var heard: String?
        var retriedWithoutGlossary = false
        var outcome: Outcome
        var mode: DictationMode = .dictation
        /// A short message to flash on the HUD after pasting (e.g. prompt mode fell back to raw text).
        var notice: String?
        /// A longer explanation shown in the menu.
        var detail: String?
        /// How long speech-to-text took (including a retry).
        var transcribeSeconds: Double?
        /// How long the AI step (cleanup or prompt writing) took, excluding time spent choosing.
        var aiSeconds: Double?
        /// "Faithful" or "Enhanced" when prompt mode offered a choice.
        var pick: String?
        /// Which AI did the cleanup or prompt writing, e.g. "Copilot CLI".
        var providerName: String?
        /// Whether the text around the cursor could be read (dictation only).
        var surroundingText: String?

        var summary: String {
            let secs = String(format: "%.1f s", audioSeconds)
            switch outcome {
            case .pasted:
                let what = mode == .prompt ? "Prompt pasted" + (pick.map { " (\($0))" } ?? "") : "Pasted"
                return what + " · \(secs) of audio"
            case .silence: return "No speech heard · \(secs) of audio"
            case .noWords: return "No words recognized · \(secs) of audio"
            case .cancelled: return "Cancelled · \(secs) of audio"
            case let .failed(message): return "Failed: \(message)"
            case .sentToFigma: return "Sent to Build · \(secs) of audio"
            }
        }

        /// e.g. "Speech-to-text 0.8 s · AI 1.9 s"
        var timing: String? {
            let parts = [transcribeSeconds.map { String(format: "Speech-to-text %.1f s", $0) },
                         aiSeconds.map { (providerName.map { "\($0) · " } ?? "") + String(format: "AI %.1f s", $0) }]
                .compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }
    private(set) var lastAttempt: DictationAttempt?
    /// The last recording, kept in memory only so it can be saved for troubleshooting.
    @ObservationIgnored private var lastSamples: [Float] = []
    private(set) var hasLastRecording = false

    var status: DictationStatus {
        let base = statusModel.status
        if base == .idle, let build = figmaBuild { return .building(build.step) }
        return base
    }

    // MARK: FigmaClaud state

    struct FigmaBuildStatus: Equatable {
        var step: String
        var steps: Int
        var startedAt: Date
        var frameName: String = ""
    }
    /// The build running in the background, if any.
    private(set) var figmaBuild: FigmaBuildStatus? {
        didSet { updateBuildBar() }
    }
    /// The user hid the progress bar for the current build.
    @ObservationIgnored private var buildBarHidden = false
    /// The history entry for the running build.
    @ObservationIgnored private var currentBuildID: UUID?
    /// How the last build ended, shown in the menu.
    private(set) var lastFigmaResult: String?
    @ObservationIgnored private let figmaRunner = FigmaClaudRunner()
    /// The app in front when the current dictation started.
    @ObservationIgnored private var frontAppAtStart: String?
    @ObservationIgnored private var pendingFigma: CheckedContinuation<FigmaDecision, Never>?

    @ObservationIgnored private let hotkeyMonitor = HotkeyMonitor()
    /// The second hotkey, for prompt mode.
    @ObservationIgnored private let promptHotkeyMonitor = HotkeyMonitor()
    /// The third hotkey, for Build (Figma).
    @ObservationIgnored private let buildHotkeyMonitor = HotkeyMonitor()
    /// Which hotkey started the current dictation.
    @ObservationIgnored private var currentMode: DictationMode = .dictation
    @ObservationIgnored private let recorder = AudioRecorder()
    @ObservationIgnored private let meetingDetector = MeetingDetector()
    @ObservationIgnored private let hud = RecordingHUD()
    @ObservationIgnored private var engine: (any SpeechEngine)?
    @ObservationIgnored private var permissionTimer: Timer?
    @ObservationIgnored private var started = false
    /// Bumped whenever a dictation is cancelled, so an in-flight transcription
    /// knows its result is no longer wanted.
    @ObservationIgnored private var pipelineGeneration = 0

    // Faithful vs. Enhanced choice (prompt mode with Claude).
    static let choiceSeconds = 5
    @ObservationIgnored private var pendingPick: CheckedContinuation<PromptPick, Never>?
    @ObservationIgnored private var choiceOffer: PromptVariants.Offer?
    @ObservationIgnored private var choiceSecondsLeft = 0
    @ObservationIgnored private var choiceTimer: Timer?

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true

        statusModel.isEnabled = preferences.isEnabled
        hotkeyMonitor.trigger = preferences.hotkeyTrigger
        hotkeyMonitor.customCombo = preferences.customCombo
        hotkeyMonitor.onAction = { [weak self] action in self?.handle(action, mode: .dictation) }
        promptHotkeyMonitor.onAction = { [weak self] action in self?.handle(action, mode: .prompt) }
        buildHotkeyMonitor.onAction = { [weak self] action in self?.handle(action, mode: .build) }
        configurePromptHotkey()
        configureBuildHotkey()
        hud.model.onCancel = { [weak self] in self?.cancelDictation() }
        hud.model.onPick = { [weak self] pick in self?.resolvePick(pick) }
        hud.model.onExpand = { [weak self] in self?.expandChoice() }
        hud.model.onFigmaDecision = { [weak self] decision in self?.resolveFigma(decision) }
        hud.model.onStopBuild = { [weak self] in self?.stopFigmaBuild() }
        hud.model.onHideBuild = { [weak self] in
            self?.buildBarHidden = true
            self?.updateBuildBar()
        }
        figmaRunner.onProgress = { [weak self] step, steps in
            guard let self else { return }
            let started = self.figmaBuild?.startedAt ?? Date()
            let frame = self.figmaBuild?.frameName ?? ""
            self.figmaBuild = FigmaBuildStatus(step: step, steps: steps, startedAt: started, frameName: frame)
            if steps > 0, let id = self.currentBuildID {
                self.buildHistory.update(id: id) { $0.addStep(step) }
            }
        }
        figmaRunner.onFinish = { [weak self] success, message in self?.figmaBuildFinished(success: success, message: message) }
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
        if preferences.autoLoadModel || preferences.speechEngine.resolved == .apple {
            loadModel()
        } else {
            markNoModel(preferences.whisperModel)
        }
    }

    /// True when the prompt key is the same as the dictation key, so it can't work.
    var promptKeyConflicts: Bool {
        Self.sameKey(preferences.promptHotkeyTrigger, preferences.promptCustomCombo,
                     preferences.hotkeyTrigger, preferences.customCombo)
    }

    /// The Build key matches the dictation key, or the prompt key while prompt mode is on.
    var buildKeyConflicts: Bool {
        let build = (preferences.buildHotkeyTrigger, preferences.buildCustomCombo)
        if Self.sameKey(build.0, build.1, preferences.hotkeyTrigger, preferences.customCombo) { return true }
        return preferences.promptModeEnabled
            && Self.sameKey(build.0, build.1, preferences.promptHotkeyTrigger, preferences.promptCustomCombo)
    }

    /// The Build key is set up and usable.
    var buildKeyActive: Bool {
        guard preferences.figmaClaudEnabled, preferences.buildHotkeyEnabled, !buildKeyConflicts else { return false }
        if preferences.buildHotkeyTrigger == .custom {
            return preferences.buildCustomCombo?.validation == .valid
        }
        return true
    }

    private static func sameKey(_ a: HotkeyTrigger, _ aCombo: KeyCombo?, _ b: HotkeyTrigger, _ bCombo: KeyCombo?) -> Bool {
        guard a == b else { return false }
        guard a == .custom else { return true }
        return aCombo != nil && aCombo == bCombo
    }

    private func configureBuildHotkey() {
        if buildHotkeyMonitor.trigger != preferences.buildHotkeyTrigger {
            buildHotkeyMonitor.trigger = preferences.buildHotkeyTrigger
        }
        if buildHotkeyMonitor.customCombo != preferences.buildCustomCombo {
            buildHotkeyMonitor.customCombo = preferences.buildCustomCombo
        }
        buildHotkeyMonitor.isEnabled = buildKeyActive
    }

    private func configurePromptHotkey() {
        if promptHotkeyMonitor.trigger != preferences.promptHotkeyTrigger {
            promptHotkeyMonitor.trigger = preferences.promptHotkeyTrigger
        }
        if promptHotkeyMonitor.customCombo != preferences.promptCustomCombo {
            promptHotkeyMonitor.customCombo = preferences.promptCustomCombo
        }
        promptHotkeyMonitor.isEnabled = preferences.promptModeEnabled && !promptKeyConflicts
    }

    /// Re-applies settings that services hold a copy of. Called from Settings.
    func applyPreferences() {
        configurePromptHotkey()
        configureBuildHotkey()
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

    /// Display name used in model status when Apple Speech is the engine.
    static let appleSpeechName = "Apple Speech"

    func loadModel() {
        let useApple = preferences.speechEngine.resolved == .apple
        let name = useApple ? Self.appleSpeechName : preferences.whisperModel
        if !useApple { preferences.autoLoadModel = true }
        statusModel.modelReady = false
        statusModel.lastError = nil
        modelState = .loading(name)
        let engine: any SpeechEngine = useApple ? AppleSpeechEngine() : WhisperKitEngine(modelName: name)
        self.engine = engine
        Task {
            do {
                try await engine.load()
                guard self.engine === engine else { return } // superseded by a newer load
                statusModel.modelReady = true
                modelState = .ready(name, loadedAt: Date(),
                                    bytesOnDisk: useApple ? nil : ModelStorage.sizeOnDisk(of: name))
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
        if let whisper = engine as? WhisperKitEngine { Task { await whisper.unload() } }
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
            _ = promptHotkeyMonitor.start()
            _ = buildHotkeyMonitor.start()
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
                    _ = self.promptHotkeyMonitor.start()
                    _ = self.buildHotkeyMonitor.start()
                    self.hotkeyActive = true
                    self.permissionTimer?.invalidate()
                    self.permissionTimer = nil
                }
            }
        }
    }

    /// How the dictation key is described in the menu ("Right Option (⌥)", "⌃⌥Space").
    var hotkeyDisplayName: String {
        Self.displayName(trigger: preferences.hotkeyTrigger, combo: preferences.customCombo)
    }

    /// Nil when prompt mode is off or its key can't be used.
    var promptHotkeyDisplayName: String? {
        guard preferences.promptModeEnabled, !promptKeyConflicts else { return nil }
        return Self.displayName(trigger: preferences.promptHotkeyTrigger, combo: preferences.promptCustomCombo)
    }

    /// Nil when there is no usable Build key.
    var buildHotkeyDisplayName: String? {
        guard buildKeyActive else { return nil }
        return Self.displayName(trigger: preferences.buildHotkeyTrigger, combo: preferences.buildCustomCombo)
    }

    private static func displayName(trigger: HotkeyTrigger, combo: KeyCombo?) -> String {
        guard trigger == .custom else { return trigger.label }
        guard let combo, combo.validation == .valid else { return "your shortcut (not set)" }
        return combo.displayString
    }

    /// Shows or hides the Dock icon to match the setting.
    func applyDockVisibility() {
        NSApplication.shared.setActivationPolicy(preferences.showInDock ? .regular : .accessory)
        // Hiding the Dock icon can push the Settings window behind other apps; bring it back.
        NSApplication.shared.activate()
    }

    /// Points Settings at Build › History; call just before opening Settings.
    func prepareBuildHistory() {
        settingsTab = .build
        buildPane = .history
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
        promptHotkeyMonitor.isPaused = paused
        buildHotkeyMonitor.isPaused = paused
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
            resolvePick(.cancelled)
            resolveFigma(.cancel)
            figmaRunner.stopPreflight()
            statusModel.phase = .idle
            hud.hide()
            resetGestures()
        }
    }

    // MARK: - Pipeline

    private func handle(_ action: HotkeyAction, mode: DictationMode) {
        if case .startRecording = action {
            beginRecording(mode: mode)
            return
        }
        // Only the hotkey that started this dictation may lock, stop or cancel it.
        guard mode == currentMode else { return }
        switch action {
        case .startRecording: break
        case .lockedOn: if statusModel.phase == .recording { hud.model.mode = .locked }
        case .cancelRecording: abortRecording()
        case .stopAndTranscribe: finishRecording()
        }
    }

    private func beginRecording(mode: DictationMode) {
        guard statusModel.canStartDictation else { return }
        let frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if mode == .build {
            // Build only works in Figma, and one build at a time.
            guard let frontApp, FigmaLinkGrabber.figmaBundleIDs.contains(frontApp) else {
                resetGestures()
                hud.flash("Build works in Figma", symbol: "hammer.fill")
                return
            }
            guard !figmaRunner.isRunning else {
                resetGestures()
                hud.flash("A build is already running", symbol: "hammer.fill")
                return
            }
        }
        currentMode = mode
        frontAppAtStart = frontApp
        // Ask web-based apps (Claude, Slack, Teams, browsers) to expose their text now,
        // so it can be read when dictation ends.
        if mode == .dictation, preferences.matchSurroundingText,
           let app = NSWorkspace.shared.frontmostApplication {
            FocusedTextContext.prepare(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
        }
        hud.model.isPromptMode = mode != .dictation
        hud.model.isBuildMode = mode == .build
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

    private func resetGestures() {
        hotkeyMonitor.resetGesture()
        promptHotkeyMonitor.resetGesture()
        buildHotkeyMonitor.resetGesture()
    }

    private func abortRecording() {
        resetGestures()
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
        let frontApp = frontAppAtStart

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
        let mode = currentMode
        let provider = mode == .dictation ? makeCleanupProvider() : makePromptProvider()
        let generation = pipelineGeneration

        Task {
            // A cancelled run must not touch state: a new dictation may already be under way.
            var isCurrent: Bool { self.pipelineGeneration == generation }
            var attempt = DictationAttempt(date: Date(), audioSeconds: seconds, outcome: .noWords, mode: mode)
            defer {
                if isCurrent {
                    self.statusModel.phase = .idle
                    self.lastAttempt = attempt
                    if attempt.outcome == .noWords {
                        self.hud.flash("No words recognized")
                    } else if case .failed = attempt.outcome {
                        self.hud.flash("Transcription failed")
                    } else if attempt.outcome == .sentToFigma {
                        self.hud.hide() // reveals the Build progress bar
                    } else if let notice = attempt.notice {
                        self.hud.flash(notice)
                    } else {
                        self.hud.hide()
                    }
                }
            }
            func cleaned(_ raw: String) -> String {
                TranscriptFilter.clean(TranscriptFilter.removePromptEcho(raw, prompt: prompt))
            }
            do {
                let transcribeStart = Date()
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
                attempt.transcribeSeconds = Date().timeIntervalSince(transcribeStart)
                attempt.heard = raw
                var text = VocabularyProcessor.process(cleaned(raw), vocabulary: vocabulary)
                guard !text.isEmpty else { return }

                if mode != .dictation {
                    if let provider, provider.supportsEnhanced {
                        // Faithful and Enhanced in one request; offer a choice when Enhanced helps.
                        self.statusModel.phase = .cleaning
                        let aiStart = Date()
                        let offer = await self.promptOffer(text, with: provider, vocabulary: vocabulary)
                        attempt.aiSeconds = Date().timeIntervalSince(aiStart)
                        attempt.providerName = provider.displayName
                        guard isCurrent else { return }
                        if let offer {
                            if let enhanced = offer.enhancedXML {
                                switch await self.choosePrompt(offer) {
                                case .faithful:
                                    text = offer.faithfulXML
                                    attempt.pick = "Faithful"
                                case .enhanced:
                                    text = enhanced
                                    attempt.pick = "Enhanced"
                                case .cancelled:
                                    attempt.outcome = .cancelled
                                    return
                                }
                                guard isCurrent else { return }
                            } else {
                                text = offer.faithfulXML
                            }
                        } else {
                            attempt.notice = "Prompt failed, pasted words"
                        }
                    } else if let provider {
                        self.statusModel.phase = .cleaning
                        let aiStart = Date()
                        if let prompt = await self.structurePrompt(text, with: provider, vocabulary: vocabulary) {
                            text = prompt
                        } else {
                            attempt.notice = "Prompt failed, pasted words"
                        }
                        attempt.aiSeconds = Date().timeIntervalSince(aiStart)
                        attempt.providerName = provider.displayName
                        guard isCurrent else { return }
                    } else {
                        attempt.notice = "Prompt mode needs AI setup"
                    }
                    attempt.detail = self.promptNotice
                } else {
                    if let provider {
                        self.statusModel.phase = .cleaning
                        let aiStart = Date()
                        text = await self.clean(text, with: provider, vocabulary: vocabulary)
                        attempt.aiSeconds = Date().timeIntervalSince(aiStart)
                        attempt.providerName = provider.displayName
                        guard isCurrent else { return }
                    }
                    // Fit the text to where it's going: lowercase mid-sentence, no stray period, spaces.
                    let context = self.preferences.matchSurroundingText ? FocusedTextContext.read() : nil
                    if let context {
                        text = ContextualFormatter.adjust(text, before: context.before, after: context.after,
                                                          preserve: vocabulary.preferredSpellings,
                                                          trailingSpaceAtEnd: self.preferences.addTrailingSpace)
                        attempt.surroundingText = "Matched to the surrounding text"
                    } else if self.preferences.matchSurroundingText, self.preferences.shortPhraseFallback,
                              let short = ContextualFormatter.shortPhraseFallback(text, preserve: vocabulary.preferredSpellings) {
                        // The app (e.g. Teams) didn't share its text: a 1–3 word dictation is treated as an edit.
                        text = short
                        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "This app"
                        attempt.surroundingText = "\(app) didn't share its text; pasted as a short edit (no capital or period)"
                    } else {
                        if self.preferences.addTrailingSpace { text += " " }
                        if self.preferences.matchSurroundingText {
                            let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "This app"
                            attempt.surroundingText = "\(app) didn't share its text, so it was pasted as is"
                        }
                    }
                }

                // Build key: go straight to the frame check and plan approval.
                // Prompt key in Figma (only when no Build key is set up): ask first.
                let wantsBuild: FigmaDecision?
                if mode == .build {
                    wantsBuild = .run
                } else if mode == .prompt, !self.buildKeyActive, self.shouldOfferFigma(frontApp: frontApp) {
                    // Offered even if prompt writing fell back to plain words: they still work as a request.
                    wantsBuild = await self.askFigma(.figmaConfirm)
                } else {
                    wantsBuild = nil
                }
                if let wantsBuild {
                    switch wantsBuild {
                    case .run, .retry:
                        guard isCurrent else { return }
                        switch await self.runFigmaFlow(prompt: text, generation: generation) {
                        case .started:
                            self.lastTranscript = text
                            attempt.outcome = .sentToFigma
                            return
                        case .paste:
                            break // fall through to pasting the prompt
                        case let .failed(message):
                            self.lastTranscript = text
                            attempt.outcome = .cancelled
                            attempt.notice = message
                            return
                        case .cancelled:
                            attempt.outcome = .cancelled
                            return
                        }
                    case .paste:
                        break
                    case .cancel:
                        attempt.outcome = .cancelled
                        return
                    }
                    guard isCurrent else { return }
                }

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

    /// Builds the provider for a mode, or explains why it can't be used right now.
    private func provider(for mode: CleanupMode) -> (provider: CleanupProvider?, problem: String?) {
        switch mode {
        case .off:
            return (nil, nil)
        case .local:
            guard AppleFoundationCleanup.isAvailable else {
                return (nil, AppleFoundationCleanup.unavailableReason ?? "Apple's on-device model is unavailable.")
            }
            return (AppleFoundationCleanup(), nil)
        case .claude:
            guard let key = KeychainStore.anthropicAPIKey, !key.isEmpty else {
                return (nil, "No Anthropic API key is saved (Settings › AI Cleanup › Claude).")
            }
            return (ClaudeCleanup(apiKey: key, model: preferences.claudeModel), nil)
        case .copilotCLI:
            guard let copilot = ExecutableLocator.find("copilot", preferred: preferences.copilotPath) else {
                return (nil, "GitHub Copilot CLI wasn't found. Install it with “brew install --cask copilot-cli”, then run “copilot login”.")
            }
            return (CopilotCLIProvider(executable: copilot, model: preferences.copilotModel), nil)
        case .localServer:
            return (OpenAICompatibleProvider(baseURL: preferences.localServerURL, apiKey: preferences.localServerKey,
                                             model: preferences.localServerModel), nil)
        }
    }

    private func makeCleanupProvider() -> CleanupProvider? {
        let (provider, problem) = provider(for: preferences.cleanupMode)
        cleanupNotice = problem
        return provider
    }

    /// The chosen prompt writer, or another one that's set up if the chosen one isn't.
    private func makePromptProvider() -> CleanupProvider? {
        let chosen: CleanupMode = preferences.promptEngine == .off ? .claude : preferences.promptEngine
        let (provider, problem) = provider(for: chosen)
        if let provider {
            promptNotice = nil
            return provider
        }
        for fallback in [CleanupMode.claude, .copilotCLI, .local] where fallback != chosen {
            if let other = self.provider(for: fallback).provider {
                promptNotice = (problem ?? "") + " Used \(fallback.shortName) instead."
                return other
            }
        }
        promptNotice = "Prompt mode has no AI to use. " + (problem ?? "")
        return nil
    }

    /// Runs a short sample cleanup with a provider and reports the result and how long it took.
    func testProvider(_ mode: CleanupMode) async -> String {
        let (provider, problem) = provider(for: mode)
        guard let provider else { return "⚠︎ " + (problem ?? "Not available.") }
        let sample = "um so this is uh a quick test of the cleanup no wait of the speed test"
        let start = Date()
        do {
            let output = try await withTimeout(seconds: provider.cleanupTimeout + 10) {
                try await provider.clean(sample, preferredSpellings: [])
            }
            let seconds = Date().timeIntervalSince(start)
            let cleaned = CleanupPrompt.sanitize(output: output, original: sample)
            return String(format: "✓ %.1f s · ", seconds) + "“" + String(cleaned.prefix(70)) + "”"
        } catch {
            return "⚠︎ " + error.localizedDescription
        }
    }

    /// Model IDs offered by the local server.
    func fetchLocalServerModels() async throws -> [String] {
        try await OpenAICompatibleProvider.fetchModels(baseURL: preferences.localServerURL,
                                                       apiKey: preferences.localServerKey)
    }

    /// Asks for Faithful and Enhanced versions. Returns nil on failure,
    /// so the caller can paste the plain words instead.
    private func promptOffer(_ text: String, with provider: CleanupProvider, vocabulary: Vocabulary) async -> PromptVariants.Offer? {
        let spellings = vocabulary.preferredSpellings
        do {
            let variants = try await withTimeout(seconds: provider.promptTimeout) {
                try await provider.promptVariants(from: text, preferredSpellings: spellings)
            }
            guard let offer = variants.offer(for: text) else {
                promptNotice = "\(provider.displayName)'s prompt didn't match what you said, so your words were pasted as is."
                return nil
            }
            return offer
        } catch {
            promptNotice = "Prompt mode failed: \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: - FigmaClaud

    private func shouldOfferFigma(frontApp: String?) -> Bool {
        guard preferences.figmaClaudEnabled, let frontApp else { return false }
        return FigmaLinkGrabber.figmaBundleIDs.contains(frontApp) && !figmaRunner.isRunning
    }

    enum FigmaFlowResult: Equatable {
        case started, paste, cancelled
        case failed(String)
    }

    /// Shows a FigmaClaud question in the HUD and waits for the answer.
    /// ⌥Return is the main action (Run / Build / Try again), ⌥P pastes, ✕ cancels.
    private func askFigma(_ mode: HUDModel.Mode) async -> FigmaDecision {
        let primary: FigmaDecision
        if case .figmaWarning = mode { primary = .retry } else { primary = .run }
        return await withCheckedContinuation { (continuation: CheckedContinuation<FigmaDecision, Never>) in
            MainActor.assumeIsolated {
                self.pendingFigma = continuation
                self.hud.show(mode: mode)
                self.hotkeyMonitor.keyInterceptor = { [weak self] code, modifiers in
                    guard let self, self.pendingFigma != nil, modifiers == [.option] else { return false }
                    switch code {
                    case 36, 76: self.resolveFigma(primary)   // Return, keypad Enter
                    case 35: self.resolveFigma(.paste)        // P
                    default: return false
                    }
                    return true
                }
            }
        }
    }

    private func resolveFigma(_ decision: FigmaDecision) {
        guard let continuation = pendingFigma else { return }
        pendingFigma = nil
        hotkeyMonitor.keyInterceptor = nil
        if decision == .cancel { hud.hide() } else { hud.show(mode: .processing) }
        continuation.resume(returning: decision)
    }

    /// Requires a selected frame, checks it read-only, and builds only after the plan is approved.
    /// Burble never picks a location itself and never writes without that approval.
    private func runFigmaFlow(prompt: String, generation: Int) async -> FigmaFlowResult {
        func isCurrent() -> Bool { pipelineGeneration == generation }
        let agent = preferences.buildAgent
        let agentPath = agent == .claudeCode
            ? FigmaClaudRunner.findClaude(preferred: preferences.claudePath)
            : ExecutableLocator.find("copilot", preferred: preferences.copilotPath)
        guard let agentPath else {
            lastFigmaResult = "⚠︎ \(agent.label) wasn't found. Set its location in Settings › Build › Setup."
            return .failed("\(agent.label) not found")
        }
        let model = agent == .claudeCode ? preferences.figmaModel : preferences.buildCopilotModel
        let tools = preferences.figmaAllowedTools.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        while isCurrent() {
            // 1. Which file and node are selected? (Copies the link, then restores the clipboard.)
            hud.show(mode: .working("Reading your selection…"))
            guard let link = await FigmaLinkGrabber.grab() else {
                let decision = await askFigma(.figmaWarning(
                    title: "Couldn't read the Figma link",
                    detail: "Keep Figma in front with a frame selected, then try again."))
                if decision == .retry { continue }
                return decision == .paste ? .paste : .cancelled
            }
            guard isCurrent() else { return .cancelled }
            guard link.nodeID != nil else {
                let decision = await askFigma(.figmaWarning(
                    title: "Select a frame first",
                    detail: "Build only works inside a frame you select. Select one in Figma, then try again."))
                if decision == .retry { continue }
                return decision == .paste ? .paste : .cancelled
            }

            // 2. Read-only check: is it a frame? Figma's editing tools are blocked for this step.
            hud.show(mode: .working("Checking your selection…"))
            let check: FigmaPreflightResult
            do {
                check = try await figmaRunner.preflight(
                    FigmaPreflight(prompt: prompt, link: link, model: model, allowedTools: tools),
                    agent: agent, executable: agentPath)
            } catch {
                guard isCurrent(), !(error is CancellationError) else { return .cancelled }
                let decision = await askFigma(.figmaWarning(title: "Couldn't check the selection",
                                                            detail: error.localizedDescription))
                if decision == .retry { continue }
                return decision == .paste ? .paste : .cancelled
            }
            guard isCurrent() else { return .cancelled }
            guard check.isFrame else {
                let name = check.nodeName.isEmpty ? "The selection" : "“\(check.nodeName)”"
                let kind = check.nodeType.isEmpty ? "not a frame" : "a \(check.nodeType.lowercased()), not a frame"
                let decision = await askFigma(.figmaWarning(
                    title: "Select a frame first",
                    detail: "\(name) is \(kind). Select a frame in Figma, then try again."))
                if decision == .retry { continue }
                return decision == .paste ? .paste : .cancelled
            }

            // 3. Approve the plan. Nothing has been written yet.
            switch await askFigma(.figmaPlan(frameName: check.nodeName, plan: check.plan)) {
            case .run:
                guard isCurrent() else { return .cancelled }
                let plan = FigmaBuildPlan(prompt: prompt, link: link, frameName: check.nodeName,
                                          approvedPlan: check.plan, model: model,
                                          allowedTools: tools)
                do {
                    try figmaRunner.start(plan: plan, agent: agent, executable: agentPath)
                    buildBarHidden = false
                    let record = BuildRecord(frameName: check.nodeName, fileKey: link.fileKey, nodeID: link.nodeID,
                                             url: link.url, prompt: prompt, plan: check.plan,
                                             model: agent.label + " · " + (model.isEmpty ? "default model" : model))
                    currentBuildID = record.id
                    buildHistory.upsert(record)
                    figmaBuild = FigmaBuildStatus(step: "Starting \(agent.label)", steps: 0, startedAt: record.startedAt,
                                                  frameName: check.nodeName)
                    lastFigmaResult = nil
                    return .started
                } catch {
                    lastFigmaResult = "⚠︎ Couldn't start \(agent.label): \(error.localizedDescription)"
                    return .failed("Couldn't start \(agent.label)")
                }
            case .paste:
                return .paste
            case .retry:
                continue
            case .cancel:
                return .cancelled
            }
        }
        return .cancelled
    }

    /// Keeps the HUD's Build progress bar in sync with the running build.
    private func updateBuildBar() {
        if let build = figmaBuild, !buildBarHidden {
            hud.background = .buildProgress(frameName: build.frameName, step: build.step,
                                            steps: build.steps, startedAt: build.startedAt)
        } else {
            hud.background = nil
        }
    }

    /// Shows the progress bar again after it was hidden.
    func showBuildBar() {
        buildBarHidden = false
        updateBuildBar()
    }

    func stopFigmaBuild() {
        figmaRunner.stop()
    }

    private func figmaBuildFinished(success: Bool, message: String) {
        let elapsed = figmaBuild.map { Date().timeIntervalSince($0.startedAt) }
        let duration = elapsed.map { String(format: " (%.0f s)", $0) } ?? ""
        figmaBuild = nil
        lastFigmaResult = (success ? "✓ " : "⚠︎ ") + message + duration
        if let id = currentBuildID {
            let status: BuildRecord.Status = success ? .succeeded : (message == "Stopped." ? .stopped : .failed)
            buildHistory.update(id: id) { $0.finish(status, message: message) }
            currentBuildID = nil
        }
        notify(title: success ? "Build finished" : "Build stopped", body: message, id: "burble.figma")
        if statusModel.phase == .idle {
            hud.flash(success ? "Built in Figma" : "Figma build stopped",
                      symbol: success ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
        }
    }

    // MARK: - Faithful vs. Enhanced choice

    /// Shows the choice in the HUD and waits. Faithful is used when the countdown ends.
    private func choosePrompt(_ offer: PromptVariants.Offer) async -> PromptPick {
        await withCheckedContinuation { (continuation: CheckedContinuation<PromptPick, Never>) in
            MainActor.assumeIsolated {
                self.pendingPick = continuation
                self.choiceOffer = offer
                self.choiceSecondsLeft = Self.choiceSeconds
                self.hud.show(mode: .choice(summary: offer.summary, secondsLeft: Self.choiceSeconds,
                                            totalSeconds: Self.choiceSeconds))
                self.hotkeyMonitor.keyInterceptor = { [weak self] code, modifiers in
                    self?.handleChoiceKey(code, modifiers) ?? false
                }
                self.choiceTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.tickChoice() }
                }
            }
        }
    }

    private func tickChoice() {
        guard pendingPick != nil, let offer = choiceOffer else { return }
        choiceSecondsLeft -= 1
        if choiceSecondsLeft <= 0 {
            resolvePick(.faithful)
        } else {
            hud.show(mode: .choice(summary: offer.summary, secondsLeft: choiceSecondsLeft,
                                   totalSeconds: Self.choiceSeconds))
        }
    }

    /// Opens the side-by-side comparison and stops the countdown.
    private func expandChoice() {
        guard pendingPick != nil, let offer = choiceOffer, let enhanced = offer.enhancedXML else { return }
        choiceTimer?.invalidate()
        choiceTimer = nil
        hud.show(mode: .compare(faithful: offer.faithfulXML, enhanced: enhanced, summary: offer.summary))
    }

    /// ⌥1 Faithful, ⌥2 Enhanced, ⌥Space compare. Returns true to swallow the key.
    private func handleChoiceKey(_ code: UInt16, _ modifiers: KeyModifiers) -> Bool {
        guard pendingPick != nil, modifiers == [.option] else { return false }
        switch code {
        case 18: resolvePick(.faithful)      // 1
        case 19: resolvePick(.enhanced)      // 2
        case 49: expandChoice()              // Space
        default: return false
        }
        return true
    }

    private func resolvePick(_ pick: PromptPick) {
        guard let continuation = pendingPick else { return }
        pendingPick = nil
        choiceOffer = nil
        choiceTimer?.invalidate()
        choiceTimer = nil
        hotkeyMonitor.keyInterceptor = nil
        if pick == .cancelled { hud.hide() } else { hud.show(mode: .processing) }
        continuation.resume(returning: pick)
    }

    /// Rewrites the transcript as a structured prompt. Returns nil on failure,
    /// so the caller can paste the plain words instead.
    private func structurePrompt(_ text: String, with provider: CleanupProvider, vocabulary: Vocabulary) async -> String? {
        let spellings = vocabulary.preferredSpellings
        do {
            let parts = try await withTimeout(seconds: provider.promptTimeout) {
                try await provider.structuredPrompt(from: text, preferredSpellings: spellings)
            }
            let grounded = parts.groundedIn(transcript: text)
            switch grounded.problem() {
            case .emptyTask:
                promptNotice = "The AI didn't find a request in what you said, so your words were pasted as is."
                return nil
            case .leakedInstructions:
                promptNotice = "The AI repeated Burble's own instructions instead of your request, so your words were pasted as is. Claude handles prompt mode more reliably than the on-device model."
                return nil
            case nil:
                return grounded.renderXML()
            }
        } catch {
            promptNotice = "Prompt mode failed: \(error.localizedDescription)"
            return nil
        }
    }

    /// Runs cleanup with a time limit. Any failure pastes the uncleaned text
    /// instead, so dictation never gets lost.
    private func clean(_ text: String, with provider: CleanupProvider, vocabulary: Vocabulary) async -> String {
        let spellings = vocabulary.preferredSpellings
        do {
            let output = try await withTimeout(seconds: provider.cleanupTimeout) {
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

    private func notify(title: String, body: String, id: String = "burble.meeting") {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func playCue(_ sound: DictationSound) {
        guard preferences.playSounds else { return }
        SoundPlayer.play(sound, volume: preferences.soundVolume)
    }
}
