import AppKit
import ServiceManagement
import UniformTypeIdentifiers
import SwiftUI
import BurbleCore

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            VocabularySettings().tabItem { Label("Vocabulary", systemImage: "character.book.closed") }
            CleanupSettings().tabItem { Label("AI Cleanup", systemImage: "sparkles") }
            MeetingSettings().tabItem { Label("Meetings", systemImage: "phone") }
            FigmaClaudSettings().tabItem { Label("Build", systemImage: "hammer") }
            PermissionSettings().tabItem { Label("Permissions", systemImage: "lock.shield") }
        }
        .frame(width: 600, height: 460)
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
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Speech model")
                    Text("Burble turns your voice into text right on this Mac. The model downloads once, then works offline, so nothing you say leaves your computer.")
                        .font(.caption)
                        .fontWeight(.regular)
                        .foregroundStyle(.secondary)
                }
            }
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

    var body: some View {
        @Bindable var prefs = controller.preferences
        Form {
            Section {
                Picker("Cleanup", selection: $prefs.cleanupMode) {
                    ForEach(CleanupMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Text("Removes filler words, fixes punctuation and applies self-corrections (“3, no wait, 4pm” → “4 p.m.”). If cleanup fails or takes over 6 seconds, the raw transcript is pasted instead.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if prefs.cleanupMode == .local {
                Section("On-device") {
                    if let reason = AppleFoundationCleanup.unavailableReason {
                        Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else {
                        Label("Apple's on-device model is ready. Nothing leaves your Mac.", systemImage: "checkmark.circle")
                            .foregroundStyle(.green)
                    }
                }
            }

            if prefs.cleanupMode == .claude || prefs.promptEngine == .claude {
                Section("Claude") {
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
                    Text("Only the transcript text is sent to Anthropic, never audio. Haiku is the fastest choice.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if let notice = controller.cleanupNotice {
                Section {
                    Label(notice, systemImage: "info.circle").foregroundStyle(.secondary)
                }
            }

            Section {
                Picker("Written by", selection: $prefs.promptEngine) {
                    Text("Claude (best structure)").tag(CleanupMode.claude)
                    Text("On-device (Apple Intelligence)").tag(CleanupMode.local)
                }
                .pickerStyle(.radioGroup)
                if prefs.promptEngine == .claude, !hasSavedKey {
                    Label("Add your Anthropic API key in the Claude section above to use Claude.",
                          systemImage: "key").font(.caption).foregroundStyle(.orange)
                }
                if prefs.promptEngine == .local, let reason = AppleFoundationCleanup.unavailableReason {
                    Label(reason, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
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
                if let notice = controller.promptNotice {
                    Label(notice, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("Prompt mode")
            } footer: {
                Text("Follows Anthropic's prompting best practices: clear instructions, reasons kept with each rule, one XML tag per kind of content, and nothing added that you didn't say. With Claude, vague requests also get an Enhanced version: the HUD offers Faithful or Enhanced (⌥1 / ⌥2, ⌥Space to compare) and pastes Faithful after 5 seconds. Uses the Claude model chosen above.")
            }
        }
        .formStyle(.grouped)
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

private struct FigmaClaudSettings: View {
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

            Section("Claude Code") {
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
                TextField("Allowed tools", text: $prefs.figmaAllowedTools, prompt: Text("mcp__figma-remote"))
                    .textFieldStyle(.roundedBorder)
                Text("Which MCP servers a build may use, comma-separated, as mcp__ plus the name from `claude mcp list`. Add mcp__fluentui to let builds look up Fluent UI components. Shell commands and file edits are always blocked.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Builds") {
                if let build = controller.figmaBuild {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("\(build.step) · step \(build.steps)")
                        Spacer()
                        Button("Stop", role: .destructive) { controller.stopFigmaBuild() }
                    }
                } else if let result = controller.lastFigmaResult {
                    Text(result).font(.callout)
                } else {
                    Text("No builds yet.").foregroundStyle(.secondary)
                }
                Text("Designs are built inside the frame you selected and approved. Undo with File › Show Version History.")
                    .font(.caption).foregroundStyle(.secondary)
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
