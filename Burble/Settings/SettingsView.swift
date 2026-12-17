import AppKit
import ServiceManagement
import UniformTypeIdentifiers
import SwiftUI
import BurbleCore

enum SettingsTab: Hashable {
    case general, vocabulary, cleanup, meetings, build, permissions
}

enum BuildPane: Hashable {
    case history, setup
}

struct SettingsView: View {
    @Environment(AppController.self) private var controller

    var body: some View {
        @Bindable var app = self.controller
        TabView(selection: $app.settingsTab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general)
            VocabularySettings().tabItem { Label("Vocabulary", systemImage: "character.book.closed") }.tag(SettingsTab.vocabulary)
            CleanupSettings().tabItem { Label("AI Cleanup", systemImage: "sparkles") }.tag(SettingsTab.cleanup)
            MeetingSettings().tabItem { Label("Meetings", systemImage: "phone") }.tag(SettingsTab.meetings)
            BuildSettings().tabItem { Label("Build", systemImage: "hammer") }.tag(SettingsTab.build)
            PermissionSettings().tabItem { Label("Permissions", systemImage: "lock.shield") }.tag(SettingsTab.permissions)
        }
        .frame(width: 620, height: 520)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Environment(AppController.self) private var controller
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    /// A preset model name, or "custom".
    @State private var modelChoice = ""
    @State private var customModel = ""
    @State private var confirmRemove = false

    var body: some View {
        @Bindable var prefs = controller.preferences
        Form {
            Section {
                LabeledContent("Status", value: controller.status.title)
                Toggle("Dictation enabled", isOn: Binding(
                    get: { prefs.isEnabled },
                    set: { controller.setEnabled($0) }
                ))
            }
            Section("Hotkey") {
                Picker("Dictation key", selection: $prefs.hotkeyTrigger) {
                    ForEach(HotkeyTrigger.allCases) { Text($0.label).tag($0) }
                }
                if prefs.hotkeyTrigger == .custom {
                    ShortcutRecorder(combo: $prefs.customCombo) { recording in
                        controller.setHotkeyPaused(recording)
                    }
                }
                Text("Hold to talk, release to paste. Double-tap to lock recording on, then tap once to stop.")
                    .font(.caption).foregroundStyle(.secondary)
                if prefs.hotkeyTrigger == .fn || prefs.promptHotkeyTrigger == .fn {
                    Text("Set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing” so the emoji picker doesn't open.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Prompt mode", isOn: $prefs.promptModeEnabled)
                if prefs.promptModeEnabled {
                    Picker("Prompt key", selection: $prefs.promptHotkeyTrigger) {
                        ForEach(HotkeyTrigger.allCases) { Text($0.label).tag($0) }
                    }
                    if prefs.promptHotkeyTrigger == .custom {
                        ShortcutRecorder(combo: $prefs.promptCustomCombo) { recording in
                            controller.setHotkeyPaused(recording)
                        }
                    }
                    if controller.promptKeyConflicts {
                        Label("The prompt key is the same as the dictation key. Pick a different one.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            } header: {
                Text("Prompt mode")
            } footer: {
                Text("Hold the prompt key and describe what you want an AI to do. Burble turns your rambling into a clear prompt with XML sections (context, task, instructions, output format) and pastes it. Choose which AI writes it in AI Cleanup.")
            }
            Section("Output") {
                Toggle(isOn: $prefs.showInDock) {
                    Text("Show in Dock")
                    Text("Burble always stays in the menu bar. Turn this on to also keep it in the Dock; clicking the Dock icon opens Settings.")
                }
                .onChange(of: prefs.showInDock) { _, _ in controller.applyDockVisibility() }
                Toggle(isOn: $prefs.matchSurroundingText) {
                    Text("Match surrounding text")
                    Text("When you dictate into an existing sentence, Burble uses lowercase, drops the trailing period and fixes spacing. Works in apps that share their text with macOS (Notes, Mail, Messages, Pages and most native apps). Words in your Vocabulary keep their capitals.")
                }
                if prefs.matchSurroundingText {
                    Toggle(isOn: $prefs.shortPhraseFallback) {
                        Text("Treat short phrases as edits in other apps")
                        Text("In apps that don't share their text (such as Teams), a dictation of one to three words is pasted without a capital letter or final period. Phrases ending in ? or ! are left as they are.")
                    }
                }
                Toggle("Add a space after each dictation", isOn: $prefs.addTrailingSpace)
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
            }
            Section("Sounds") {
                Toggle("Play start/stop sounds", isOn: $prefs.playSounds)
                if prefs.playSounds {
                    soundPicker("Start sound", selection: $prefs.startSound)
                    soundPicker("Stop sound", selection: $prefs.stopSound)
                    LabeledContent("Volume") {
                        HStack {
                            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                            Slider(value: $prefs.soundVolume, in: 0...1, onEditingChanged: { editing in
                                // Preview the new level when the slider is released.
                                guard !editing else { return }
                                let sample = prefs.startSound != .none ? prefs.startSound : prefs.stopSound
                                SoundPlayer.play(sample, volume: prefs.soundVolume)
                            })
                            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: 260)
                    }
                }
            }
            Section {
                Picker("Engine", selection: $prefs.speechEngine) {
                    ForEach(SpeechEngineKind.allCases) { kind in
                        if kind == .automatic {
                            Text("Automatic (\(SpeechEngineKind.automatic.resolved == .apple ? "Apple Speech" : "Whisper"))").tag(kind)
                        } else {
                            Text(kind.label).tag(kind)
                        }
                    }
                }
                if prefs.speechEngine.resolved == .apple {
                    let onDevice = AppleSpeechEngine.supportsOnDevice
                    Label(onDevice
                          ? "Apple Speech runs on this Mac. Your Vocabulary words are used as hints."
                          : "On this Mac, Apple Speech sends your audio to Apple's servers to transcribe it (this Mac can't do it on-device). Your Vocabulary words are used as hints.",
                          systemImage: onDevice ? "lock.fill" : "icloud")
                        .font(.caption)
                        .foregroundStyle(onDevice ? Color.secondary : Color.orange)
                    HStack(alignment: .center) {
                        modelStatus
                        Spacer()
                    }
                } else {
                    if WhisperKitEngine.isIntelMac {
                        Label("Whisper crashes on Intel Macs because of a bug in the WhisperKit library. Choose Automatic or Apple Speech.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Picker("Model", selection: $modelChoice) {
                        ForEach(SpeechModelPreset.all) { Text($0.title).tag($0.id) }
                        Text("Custom…").tag("custom")
                    }
                    if let preset = SpeechModelPreset.all.first(where: { $0.id == modelChoice }) {
                        Text(preset.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    if modelChoice == "custom" {
                        TextField("Model name", text: $customModel,
                                  prompt: Text("e.g. openai_whisper-medium.en"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                        Text("Any model name from Argmax's WhisperKit collection on Hugging Face.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(alignment: .center) {
                        modelStatus
                        Spacer()
                        modelAction
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Speech model")
                    Text(prefs.speechEngine.resolved == .apple
                         ? "Burble turns your voice into text with Apple's speech recognizer."
                         : "Burble turns your voice into text right on this Mac. The model downloads once, then works offline, so nothing you say leaves your computer.")
                        .font(.caption)
                        .fontWeight(.regular)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: prefs.speechEngine) { _, _ in controller.loadModel() }
            .onAppear(perform: syncModelChoice)
            .confirmationDialog("Remove the speech model?", isPresented: $confirmRemove) {
                Button("Remove", role: .destructive) { controller.removeModel() }
            } message: {
                Text("Dictation won't work until you download a model again. \(freedSpaceText)")
            }
        }
        .formStyle(.grouped)
        .onChange(of: prefs.hotkeyTrigger) { _, _ in controller.applyPreferences() }
        .onChange(of: prefs.customCombo) { _, _ in controller.applyPreferences() }
        .onChange(of: prefs.promptModeEnabled) { _, _ in controller.applyPreferences() }
        .onChange(of: prefs.promptHotkeyTrigger) { _, _ in controller.applyPreferences() }
        .onChange(of: prefs.promptCustomCombo) { _, _ in controller.applyPreferences() }
    }

    /// The model the picker currently points at.
    private var selectedModel: String {
        modelChoice == "custom" ? customModel.trimmingCharacters(in: .whitespaces) : modelChoice
    }

    private func syncModelChoice() {
        let current = controller.preferences.whisperModel
        if SpeechModelPreset.all.contains(where: { $0.id == current }) {
            modelChoice = current
        } else {
            modelChoice = "custom"
            customModel = current
        }
    }

    private func useSelectedModel() {
        controller.preferences.whisperModel = selectedModel
        controller.loadModel()
    }

    private var freedSpaceText: String {
        guard case let .ready(_, _, bytes?) = controller.modelState else { return "" }
        return "This frees \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))."
    }

    @ViewBuilder private var modelAction: some View {
        let state = controller.modelState
        let isSelected = state.modelName == selectedModel
        if selectedModel.isEmpty {
            EmptyView()
        } else {
            switch state {
            case .loading:
                EmptyView()
            case .ready where isSelected:
                Button("Remove…", role: .destructive) { confirmRemove = true }
            case .notInstalled where isSelected:
                Button("Download", action: useSelectedModel).buttonStyle(.borderedProminent)
            case .failed where isSelected:
                Button("Try Again", action: useSelectedModel).buttonStyle(.borderedProminent)
            default:
                Button("Download & Use", action: useSelectedModel).buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder private var modelStatus: some View {
        switch controller.modelState {
        case let .loading(name):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading) {
                    Text("Getting \(SpeechModelPreset.title(for: name)) ready…")
                    Text("The first download can take a few minutes.").font(.caption).foregroundStyle(.secondary)
                }
            }
        case let .ready(name, loadedAt, bytes):
            Label {
                VStack(alignment: .leading) {
                    Text(name == selectedModel ? "Ready" : "In use: \(SpeechModelPreset.title(for: name))")
                    Text([bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) + " on disk" },
                          "loaded at \(loadedAt.formatted(date: .omitted, time: .shortened))"]
                            .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case .notInstalled:
            Label {
                VStack(alignment: .leading) {
                    Text("No speech model downloaded")
                    Text("Download one to start dictating.").font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "arrow.down.circle").foregroundStyle(.secondary)
            }
        case let .failed(name, message):
            Label {
                VStack(alignment: .leading) {
                    Text("Couldn't load \(SpeechModelPreset.title(for: name))")
                    Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }

    /// A sound menu that previews the sound when changed, plus a ▶︎ button to replay it.
    private func soundPicker(_ title: String, selection: Binding<DictationSound>) -> some View {
        HStack {
            Picker(title, selection: selection) {
                ForEach(DictationSound.allCases) { Text($0.label).tag($0) }
            }
            .onChange(of: selection.wrappedValue) { _, sound in
                SoundPlayer.play(sound, volume: controller.preferences.soundVolume)
            }
            Button {
                SoundPlayer.play(selection.wrappedValue, volume: controller.preferences.soundVolume)
            } label: {
                Image(systemName: "play.circle")
            }
            .buttonStyle(.borderless)
            .disabled(selection.wrappedValue == .none)
            .help("Preview")
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

// MARK: - Vocabulary

private struct VocabularySettings: View {
    @Environment(AppController.self) private var controller
    @State private var newTerm = ""
    @State private var newHeard = ""
    @State private var newWritten = ""

    var body: some View {
        let store = controller.vocabularyStore
        Form {
            Section {
                HStack {
                    TextField("Add a word, name or acronym", text: $newTerm)
                        .onSubmit(addTerm)
                    Button("Add", action: addTerm).disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(store.vocabulary.terms, id: \.self) { term in
                    HStack {
                        Text(term)
                        Spacer()
                        Button(role: .destructive) {
                            store.vocabulary.terms.removeAll { $0 == term }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Dictionary")
            } footer: {
                Text("Steers recognition toward these spellings and fixes their capitalization.")
            }

            Section {
                HStack {
                    TextField("When I say…", text: $newHeard)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField("write…", text: $newWritten).onSubmit(addRule)
                    Button("Add", action: addRule)
                        .disabled(newHeard.trimmingCharacters(in: .whitespaces).isEmpty
                                  || newWritten.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(store.vocabulary.rules) { rule in
                    HStack {
                        Text(rule.heard)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(rule.written).bold()
                        Spacer()
                        Button(role: .destructive) {
                            store.vocabulary.rules.removeAll { $0.id == rule.id }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Replacements")
            } footer: {
                Text("Whole-word, case-insensitive. Example: “burble app” → “Burble”.")
            }
        }
        .formStyle(.grouped)
    }

    private func addTerm() {
        controller.vocabularyStore.addTerm(newTerm)
        newTerm = ""
    }

    private func addRule() {
        controller.vocabularyStore.addRule(heard: newHeard, written: newWritten)
        newHeard = ""
        newWritten = ""
    }
}

// MARK: - Cleanup

private struct CleanupSettings: View {
    @Environment(AppController.self) private var controller
    @State private var apiKeyDraft = ""
    @State private var hasSavedKey = KeychainStore.anthropicAPIKey != nil
    @State private var serverModels: [String] = []
    @State private var serverModelsError: String?

    private var promptChoices: [CleanupMode] { CleanupMode.allCases.filter { $0 != .off } }

    var body: some View {
        @Bindable var prefs = controller.preferences
        let uses: (CleanupMode) -> Bool = { prefs.cleanupMode == $0 || prefs.promptEngine == $0 }
        Form {
            Section {
                Picker("Cleanup", selection: $prefs.cleanupMode) {
                    ForEach(CleanupMode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Prompt mode", selection: $prefs.promptEngine) {
                    ForEach(promptChoices) { Text($0.label).tag($0) }
                }
                Text("Cleanup removes filler words, fixes punctuation and applies self-corrections (“3, no wait, 4pm” → “4 p.m.”). Prompt mode turns what you say into a structured prompt. If the AI fails or is too slow, your plain words are pasted instead. Compare speeds with each provider's Test speed button, or check “AI x.x s” under Last dictation in the menu.")
                    .font(.caption).foregroundStyle(.secondary)
                if let notice = controller.cleanupNotice {
                    Label(notice, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                }
                if let notice = controller.promptNotice {
                    Label(notice, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("Which AI to use")
            }

            if uses(.local) {
                Section("On-device") {
                    if let reason = AppleFoundationCleanup.unavailableReason {
                        Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else {
                        Label("Apple's on-device model is ready. Nothing leaves your Mac.", systemImage: "checkmark.circle")
                            .foregroundStyle(.green)
                    }
                    TestSpeedRow(mode: .local)
                }
            }

            if uses(.claude) {
                Section("Claude API") {
                    Picker("Model", selection: $prefs.claudeModel) {
                        ForEach(ClaudeMessages.availableModels, id: \.self) { Text($0).tag($0) }
                    }
                    HStack {
                        SecureField(hasSavedKey ? "API key saved in Keychain" : "Anthropic API key", text: $apiKeyDraft)
                        Button("Save") {
                            KeychainStore.anthropicAPIKey = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            apiKeyDraft = ""
                            hasSavedKey = KeychainStore.anthropicAPIKey != nil
                        }
                        .disabled(apiKeyDraft.isEmpty)
                        if hasSavedKey {
                            Button("Remove", role: .destructive) {
                                KeychainStore.anthropicAPIKey = nil
                                hasSavedKey = false
                            }
                        }
                    }
                    TestSpeedRow(mode: .claude)
                    Text("Only the transcript text is sent to Anthropic, never audio. Haiku is the fastest choice.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if uses(.copilotCLI) {
                Section("GitHub Copilot CLI") {
                    let found = ExecutableLocator.find("copilot", preferred: prefs.copilotPath)
                    LabeledContent("Status") {
                        if let found {
                            Label("Found at \(found)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Label("Not found", systemImage: "xmark.circle").foregroundStyle(.red)
                        }
                    }
                    TextField("Location", text: $prefs.copilotPath, prompt: Text("Automatic"))
                        .textFieldStyle(.roundedBorder)
                    TextField("Model", text: $prefs.copilotModel, prompt: Text("Copilot's default, e.g. claude-haiku-4.5"))
                        .textFieldStyle(.roundedBorder)
                    TestSpeedRow(mode: .copilotCLI)
                    Text("Uses your GitHub Copilot subscription through GitHub's official command-line tool. Install it with “brew install --cask copilot-cli”, then run “copilot login” once in Terminal. It starts a new process for every request, so it's a few seconds slower than an API. Runs with no tools: it can't run commands or change files.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if uses(.localServer) {
                Section("Local server (OpenAI-compatible)") {
                    TextField("Address", text: $prefs.localServerURL, prompt: Text(OpenAIChat.defaultBaseURL))
                        .textFieldStyle(.roundedBorder)
                    TextField("Key", text: $prefs.localServerKey, prompt: Text(OpenAIChat.defaultAPIKey))
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Picker("Model", selection: $prefs.localServerModel) {
                            Text("Server default").tag("")
                            if !prefs.localServerModel.isEmpty, !serverModels.contains(prefs.localServerModel) {
                                Text(prefs.localServerModel).tag(prefs.localServerModel)
                            }
                            ForEach(serverModels, id: \.self) { Text($0).tag($0) }
                        }
                        Button("Refresh") { refreshModels() }
                    }
                    if let serverModelsError {
                        Label(serverModelsError, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                    }
                    TestSpeedRow(mode: .localServer)
                    Text("For a local bridge such as Kobashi, which forwards requests to your GitHub Copilot subscription. Start it first; the defaults match Kobashi (address \(OpenAIChat.defaultBaseURL), key \(OpenAIChat.defaultAPIKey)).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                DisclosureGroup("Example") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("You say:").font(.caption).foregroundStyle(.secondary)
                        Text("“so um I need a cover letter for a product designer job at a fintech, keep it under 300 words, I don't want it to sound cheesy, oh and mention my eight years at agencies”")
                            .font(.caption)
                        Text("Burble pastes:").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                        Text("""
                        <context>
                        I'm applying for a product designer role at a fintech company. I have eight years of agency experience.
                        </context>
                        <task>
                        Write a cover letter for this role.
                        </task>
                        <instructions>
                        1. Mention my eight years of agency experience.
                        </instructions>
                        <output_format>
                        Under 300 words, in a sincere, plain-spoken tone rather than a cheesy one.
                        </output_format>
                        """)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                    }
                    .padding(.top, 4)
                }
            } header: {
                Text("Prompt mode")
            } footer: {
                Text("Follows Anthropic's prompting best practices: clear instructions, reasons kept with each rule, one XML tag per kind of content, and nothing added that you didn't say. With Claude, Copilot CLI or a local server, vague requests also get an Enhanced version: the HUD offers Faithful or Enhanced (⌥1 / ⌥2, ⌥Space to compare) and pastes Faithful after 5 seconds.")
            }
        }
        .formStyle(.grouped)
        .onAppear { if prefs.promptEngine == .off { prefs.promptEngine = .claude } }
    }

    private func refreshModels() {
        serverModelsError = nil
        Task {
            do {
                serverModels = try await controller.fetchLocalServerModels()
                if serverModels.isEmpty { serverModelsError = "The server didn't list any models." }
            } catch {
                serverModels = []
                serverModelsError = "Couldn't reach the server: \(error.localizedDescription)"
            }
        }
    }
}

/// "Test speed" for one provider: runs a sample cleanup and shows the time and result.
private struct TestSpeedRow: View {
    @Environment(AppController.self) private var controller
    let mode: CleanupMode
    @State private var result: String?
    @State private var running = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Button(running ? "Testing…" : "Test speed") {
                running = true
                result = nil
                Task {
                    result = await controller.testProvider(mode)
                    running = false
                }
            }
            .disabled(running)
            if running { ProgressView().controlSize(.small) }
            if let result {
                Text(result)
                    .font(.caption)
                    .foregroundStyle(result.hasPrefix("✓") ? Color.secondary : Color.orange)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        }
    }
}

// MARK: - Meetings

private struct MeetingSettings: View {
    @Environment(AppController.self) private var controller
    @State private var newName = ""
    @State private var newBundleID = ""
    @State private var addMessage: String?
    @State private var liveInputs: [String] = []

    var body: some View {
        @Bindable var prefs = controller.preferences
        Form {
            Section {
                if let app = controller.statusModel.meetingAppName {
                    Label("\(app) is in a call\(controller.meetingOverride ? " (override on)" : "")",
                          systemImage: "phone.fill")
                } else {
                    Label("No call detected", systemImage: "phone")
                }
            } footer: {
                Text("Dictation pauses while one of these apps is using the microphone, and resumes when the call ends. Use “Use anyway during this call” in the menu to override.")
            }

            Section("Pause dictation during calls in") {
                ForEach(prefs.watchedApps) { app in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(app.name)
                            Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            prefs.watchedApps.removeAll { $0.id == app.id }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                    }
                }
                HStack {
                    Button("Choose App…", action: chooseApp)
                    Menu("Add Common App") {
                        ForEach(MeetingPolicy.suggestedApps) { app in
                            Button(app.name) { _ = add(name: app.name, bundleID: app.bundleID) }
                                .disabled(prefs.watchedApps.contains { $0.bundleID == app.bundleID })
                        }
                    }
                    .fixedSize()
                    Spacer()
                    Button("Reset to Teams only") {
                        prefs.watchedApps = MeetingPolicy.defaultWatchedApps
                        addMessage = nil
                    }
                }
                if let addMessage {
                    Text(addMessage).font(.caption).foregroundStyle(.orange)
                }
            }

            Section {
                HStack {
                    TextField("Name", text: $newName, prompt: Text("Name (e.g. Zoom)"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                    TextField("Bundle ID", text: $newBundleID, prompt: Text("Bundle ID (e.g. us.zoom.xos)"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addTyped)
                    Button("Add", action: addTyped)
                        .disabled(newBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Add by bundle ID")
            } footer: {
                Text("Most people won't need this. “Choose App…” fills it in for you.")
            }

            Section("Troubleshooting") {
                Button("Show apps using the microphone now") {
                    liveInputs = controller.currentAudioInputApps()
                }
                if !liveInputs.isEmpty {
                    ForEach(liveInputs, id: \.self) { Text($0).font(.system(.caption, design: .monospaced)) }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: prefs.watchedApps) { _, _ in controller.applyPreferences() }
    }

    private func addTyped() {
        if add(name: newName, bundleID: newBundleID) {
            newName = ""
            newBundleID = ""
        }
    }

    /// Opens a file picker on /Applications and reads the chosen app's bundle ID.
    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = "Choose a call or meeting app"
        panel.prompt = "Add"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else {
            addMessage = "Couldn't read that app's bundle ID."
            return
        }
        let name = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
        add(name: name, bundleID: bundleID)
    }

    @discardableResult
    private func add(name: String, bundleID: String) -> Bool {
        let prefs = controller.preferences
        switch MeetingPolicy.adding(name: name, bundleID: bundleID, to: prefs.watchedApps) {
        case let .added(list):
            prefs.watchedApps = list
            addMessage = nil
            return true
        case .emptyBundleID:
            addMessage = "Enter a bundle ID, or use “Choose App…”."
        case .invalidBundleID:
            addMessage = "“\(bundleID)” doesn't look like a bundle ID (they look like us.zoom.xos)."
        case let .alreadyWatched(existing):
            addMessage = "\(existing) is already in the list."
        }
        return false
    }
}

// MARK: - Build (FigmaClaud)

private struct BuildSetupView: View {
    @Environment(AppController.self) private var controller
    @State private var detectedClaude: String?

    var body: some View {
        @Bindable var prefs = controller.preferences
        Form {
            Section {
                Toggle("Offer to build prompts in Figma", isOn: $prefs.figmaClaudEnabled)
            } footer: {
                Text("Select a frame in Figma, hold the prompt key and describe a design. Burble writes the prompt and asks “Build this in Figma?”. It then checks, read-only, that a frame is selected and shows a plan. Nothing is written until you click “Build in this frame”, and Claude builds only inside that frame. Builds run on your Claude plan (Max), not API billing: Burble removes any API key from Claude Code's environment.")
            }

            Section {
                Toggle("Dedicated Build key", isOn: $prefs.buildHotkeyEnabled)
                if prefs.buildHotkeyEnabled {
                    Picker("Build key", selection: $prefs.buildHotkeyTrigger) {
                        ForEach(HotkeyTrigger.allCases) { Text($0.label).tag($0) }
                    }
                    if prefs.buildHotkeyTrigger == .custom {
                        ShortcutRecorder(combo: $prefs.buildCustomCombo) { recording in
                            controller.setHotkeyPaused(recording)
                        }
                    }
                    if controller.buildKeyConflicts {
                        Label("This key is already used for dictation or prompts. Pick a different one.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if prefs.buildHotkeyTrigger == .fn {
                        Text("Set System Settings › Keyboard › “Press 🌐 key to” to “Do Nothing” so the emoji picker doesn't open.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Build key")
            } footer: {
                Text(prefs.buildHotkeyEnabled
                     ? "In Figma, hold the Build key and describe the design. Burble writes the prompt, then goes straight to the frame check and the plan for your approval. Outside Figma it does nothing. Your prompt key goes back to just pasting prompts."
                     : "Without a Build key, the prompt key asks “Build this in Figma?” when Figma is in front.")
            }

            Section {
                Picker("Agent", selection: $prefs.buildAgent) {
                    ForEach(BuildAgent.allCases) { Text($0.label).tag($0) }
                }
                if prefs.buildAgent == .claudeCode {
                    LabeledContent("Status") {
                        if let detectedClaude {
                            Label("Found at \(detectedClaude)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Label("Not found", systemImage: "xmark.circle").foregroundStyle(.red)
                        }
                    }
                    TextField("Location", text: $prefs.claudePath, prompt: Text("Automatic (~/.local/bin/claude)"))
                        .textFieldStyle(.roundedBorder)
                    Picker("Model", selection: $prefs.figmaModel) {
                        Text("Sonnet (recommended)").tag("sonnet")
                        Text("Opus (best, uses limits fastest)").tag("opus")
                        Text("Haiku (fastest)").tag("haiku")
                        Text("My Claude Code default").tag("")
                    }
                } else {
                    let copilot = ExecutableLocator.find("copilot", preferred: prefs.copilotPath)
                    LabeledContent("Status") {
                        if let copilot {
                            Label("Found at \(copilot)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Label("Not found", systemImage: "xmark.circle").foregroundStyle(.red)
                        }
                    }
                    TextField("Location", text: $prefs.copilotPath, prompt: Text("Automatic"))
                        .textFieldStyle(.roundedBorder)
                    TextField("Model", text: $prefs.buildCopilotModel, prompt: Text("Copilot's default, e.g. claude-sonnet-4.5"))
                        .textFieldStyle(.roundedBorder)
                    Text("Builds use your GitHub Copilot subscription. One-time setup in Terminal: run “copilot login”, then add your Figma MCP server to Copilot CLI with the same name as below (e.g. figma-remote) and sign in to Figma. Progress steps may be less detailed than with Claude Code; the result still appears in Build history.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                TextField("Allowed tools", text: $prefs.figmaAllowedTools, prompt: Text("mcp__figma-remote"))
                    .textFieldStyle(.roundedBorder)
                Text("Which MCP servers a build may use, comma-separated, as mcp__ plus the server name (e.g. mcp__figma-remote). Add mcp__fluentui to let builds look up Fluent UI components. Shell commands and file edits are always blocked.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Agent")
            }

        }
        .formStyle(.grouped)
        .onAppear { detectedClaude = FigmaClaudRunner.findClaude(preferred: prefs.claudePath) }
        .onChange(of: prefs.buildHotkeyEnabled) { _, _ in controller.applyPreferences() }
        .onChange(of: prefs.buildHotkeyTrigger) { _, _ in controller.applyPreferences() }
        .onChange(of: prefs.buildCustomCombo) { _, _ in controller.applyPreferences() }
        .onChange(of: prefs.figmaClaudEnabled) { _, _ in controller.applyPreferences() }
        .onChange(of: prefs.claudePath) { _, path in detectedClaude = FigmaClaudRunner.findClaude(preferred: path) }
    }
}

// MARK: - Build: History | Setup

private struct BuildSettings: View {
    @Environment(AppController.self) private var controller

    var body: some View {
        @Bindable var app = self.controller
        VStack(spacing: 0) {
            Picker("View", selection: $app.buildPane) {
                Text("History").tag(BuildPane.history)
                Text("Setup").tag(BuildPane.setup)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
            .padding(.top, 12)
            switch app.buildPane {
            case .history: BuildHistoryView()
            case .setup: BuildSetupView()
            }
        }
    }
}

private struct BuildHistoryView: View {
    @Environment(AppController.self) private var controller
    @State private var selectedID: UUID?

    var body: some View {
        let records = controller.buildHistory.records
        let running = records.first { $0.status == .running }
        let finished = records.filter { $0.status != .running }
        Form {
            Section {
                if let running {
                    Button { selectedID = running.id } label: {
                        RunningBuildCard(record: running)
                    }
                    .buttonStyle(.plain)
                } else {
                    Label("No build running", systemImage: "hammer")
                        .foregroundStyle(.secondary)
                }
                if let issue = controller.lastFigmaResult, issue.hasPrefix("⚠︎"), running == nil {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Build history")
                    Text(records.isEmpty
                         ? "Select a frame in Figma and hold your Build key to start a build."
                         : "\(records.count) build\(records.count == 1 ? "" : "s"), newest first. Click a build for details.")
                        .font(.caption).fontWeight(.regular).foregroundStyle(.secondary)
                }
            }

            if !finished.isEmpty {
                Section("Recent builds") {
                    ForEach(finished) { record in
                        Button { selectedID = record.id } label: { BuildRow(record: record) }
                            .buttonStyle(.plain)
                    }
                }
                Section {
                    Button("Clear history", role: .destructive) { controller.buildHistory.clearFinished() }
                } footer: {
                    Text("Designs are built only inside the frame you approved. Undo any build with File › Show Version History in Figma.")
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: Binding(get: { selectedID.map(SelectedBuild.init) },
                             set: { selectedID = $0?.id })) { selection in
            BuildDetailView(recordID: selection.id)
                .environment(controller)
        }
    }
}

private struct SelectedBuild: Identifiable {
    let id: UUID
}

private struct BuildStatusIcon: View {
    let status: BuildRecord.Status

    var body: some View {
        switch status {
        case .running: ProgressView().controlSize(.small)
        case .succeeded: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .stopped: Image(systemName: "stop.circle.fill").foregroundStyle(.secondary)
        }
    }
}

private func durationText(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds))
    return total >= 60 ? String(format: "%d:%02d", total / 60, total % 60) : "\(total) s"
}

private struct RunningBuildCard: View {
    @Environment(AppController.self) private var controller
    let record: BuildRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "hammer.fill").foregroundStyle(.purple)
                    .symbolEffect(.pulse, options: .repeating)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Building in “\(record.displayFrameName)”").font(.headline)
                    TimelineView(.periodic(from: record.startedAt, by: 1)) { context in
                        Text("\(record.currentStep) · step \(record.steps.count) · \(durationText(context.date.timeIntervalSince(record.startedAt)))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Stop", role: .destructive) { controller.stopFigmaBuild() }
            }
            ProgressView().progressViewStyle(.linear).tint(.purple)
            Text("Prompt: \(record.promptPreview(maxLength: 120))")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

private struct BuildRow: View {
    let record: BuildRecord

    var body: some View {
        HStack(spacing: 10) {
            BuildStatusIcon(status: record.status).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.displayFrameName)
                Text(record.promptPreview(maxLength: 80))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(record.startedAt.formatted(.relative(presentation: .named)))
                    .font(.caption).foregroundStyle(.secondary)
                if let duration = record.duration {
                    Text(durationText(duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}

/// The secondary screen for one build: result, prompt, plan, steps and details.
private struct BuildDetailView: View {
    @Environment(AppController.self) private var controller
    @Environment(\.dismiss) private var dismiss
    let recordID: UUID

    var body: some View {
        Group {
            if let record = controller.buildHistory.record(id: recordID) {
                content(record)
            } else {
                VStack(spacing: 12) {
                    Text("This build is no longer in the history.")
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
                .padding(40)
            }
        }
        .frame(width: 600, height: 580)
    }

    private func content(_ record: BuildRecord) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                BuildStatusIcon(status: record.status).font(.title2).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.displayFrameName).font(.title3.weight(.semibold))
                    Text(statusLine(record)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if record.status == .running {
                    Button("Stop", role: .destructive) { controller.stopFigmaBuild() }
                }
                if let url = URL(string: record.url) {
                    Button("Open in Figma") { NSWorkspace.shared.open(url) }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    DetailSection("Result") {
                        Text(record.message.isEmpty ? (record.status == .running ? "Still building…" : "No message.") : record.message)
                            .textSelection(.enabled)
                    }
                    DetailSection("Prompt", trailing: {
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(record.prompt, forType: .string)
                        }
                        .controlSize(.small)
                    }) {
                        Text(record.prompt)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if !record.plan.isEmpty {
                        DetailSection("Approved plan") {
                            Text(record.plan).textSelection(.enabled)
                        }
                    }
                    DetailSection("Steps (\(record.steps.count))") {
                        if record.steps.isEmpty {
                            Text("No steps recorded.").foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(record.steps.enumerated()), id: \.offset) { _, step in
                                    HStack(spacing: 10) {
                                        Text("+" + durationText(step.date.timeIntervalSince(record.startedAt)))
                                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                            .frame(width: 56, alignment: .trailing)
                                        Text(step.label).font(.callout)
                                    }
                                }
                            }
                        }
                    }
                    DetailSection("Details") {
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent("Model", value: record.model)
                            LabeledContent("Started", value: record.startedAt.formatted(date: .abbreviated, time: .shortened))
                            if let duration = record.duration {
                                LabeledContent("Duration", value: durationText(duration))
                            }
                            LabeledContent("Figma file", value: record.fileKey)
                            if let node = record.nodeID { LabeledContent("Frame node", value: node) }
                        }
                        .font(.callout)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func statusLine(_ record: BuildRecord) -> String {
        let when = record.startedAt.formatted(date: .abbreviated, time: .shortened)
        switch record.status {
        case .running: return "Running · started \(when)"
        case .succeeded: return "Finished · \(when)" + (record.duration.map { " · \(durationText($0))" } ?? "")
        case .failed: return "Failed · \(when)"
        case .stopped: return "Stopped · \(when)"
        }
    }
}

private struct DetailSection<Content: View, Trailing: View>: View {
    let title: String
    let trailing: Trailing
    let content: Content

    init(_ title: String, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                trailing
            }
            content
        }
    }
}

extension DetailSection where Trailing == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, trailing: { EmptyView() }, content: content)
    }
}

// MARK: - Permissions

private struct PermissionSettings: View {
    @Environment(AppController.self) private var controller

    var body: some View {
        let p = controller.permissions
        Form {
            Section {
                row("Microphone", "Record your voice.", granted: p.microphone, pane: .microphone)
                row("Accessibility", "Paste text into other apps.", granted: p.accessibility, pane: .accessibility)
                row("Input Monitoring", "Notice the dictation key in any app.", granted: p.inputMonitoring, pane: .inputMonitoring)
            } footer: {
                Text("If you rebuild Burble in Xcode and the hotkey stops working, remove Burble from these lists and add it again.")
            }
            Section {
                HStack {
                    Button("Check again") { controller.refreshPermissions() }
                    Spacer()
                    if let checked = controller.permissionsCheckedAt {
                        let missing = [p.microphone, p.accessibility, p.inputMonitoring].filter { !$0 }.count
                        Label(
                            missing == 0
                                ? "All permissions granted · checked \(checked.formatted(date: .omitted, time: .standard))"
                                : "\(missing) missing · checked \(checked.formatted(date: .omitted, time: .standard))",
                            systemImage: missing == 0 ? "checkmark.seal.fill" : "exclamationmark.circle.fill"
                        )
                        .font(.callout)
                        .foregroundStyle(missing == 0 ? .green : .orange)
                        .id(checked) // re-run the fade-in on every check
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: controller.permissionsCheckedAt)
            }
        }
        .formStyle(.grouped)
        .onAppear { controller.refreshPermissions() }
    }

    private func row(_ title: String, _ detail: String, granted: Bool, pane: Permissions.Pane) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(granted ? .green : .red)
            VStack(alignment: .leading) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Open Settings") { Permissions.openSettings(pane) }
            }
        }
    }
}
