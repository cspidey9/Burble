import CoreGraphics
import Foundation
import Observation
import BurbleCore

/// The key you hold to dictate. Modifier-only keys never type a character, so
/// holding one cannot leak stray text into the app you are dictating into.
enum HotkeyTrigger: String, CaseIterable, Identifiable, Codable {
    case rightOption
    case rightCommand
    case rightControl
    case fn
    /// A user-recorded combination (see `Preferences.customCombo`).
    case custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .rightOption: return "Right Option (⌥)"
        case .rightCommand: return "Right Command (⌘)"
        case .rightControl: return "Right Control (⌃)"
        case .fn: return "Fn / Globe (🌐)"
        case .custom: return "Custom shortcut…"
        }
    }

    /// Virtual key code reported in `flagsChanged` events (unused for `.custom`).
    var keyCode: Int64 {
        switch self {
        case .rightOption: return 61
        case .rightCommand: return 54
        case .rightControl: return 62
        case .fn: return 63
        case .custom: return -1
        }
    }

    /// Whether this specific key is down. Right-side modifiers are checked with
    /// device-dependent bits so the left-hand key never triggers dictation.
    func isPressed(in flags: CGEventFlags) -> Bool {
        let raw = flags.rawValue
        switch self {
        case .rightOption: return raw & 0x0000_0040 != 0   // NX_DEVICERALTKEYMASK
        case .rightCommand: return raw & 0x0000_0010 != 0  // NX_DEVICERCMDKEYMASK
        case .rightControl: return raw & 0x0000_2000 != 0  // NX_DEVICERCTLKEYMASK
        case .fn: return flags.contains(.maskSecondaryFn)
        case .custom: return false
        }
    }
}

/// Which speech-to-text engine to use.
enum SpeechEngineKind: String, CaseIterable, Identifiable, Codable {
    /// Apple Speech on Intel Macs (WhisperKit crashes there), Whisper on Apple silicon.
    case automatic
    case whisper
    case apple

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: return "Automatic"
        case .whisper: return "Whisper (on this Mac)"
        case .apple: return "Apple Speech"
        }
    }

    /// The engine actually used on this Mac.
    var resolved: SpeechEngineKind {
        guard self == .automatic else { return self }
        return WhisperKitEngine.isIntelMac ? .apple : .whisper
    }
}

/// The speech models offered in Settings. Any other WhisperKit model can be typed in as "Custom".
struct SpeechModelPreset: Identifiable, Hashable {
    let id: String      // WhisperKit model name
    let title: String
    let detail: String

    static let all: [SpeechModelPreset] = [
        SpeechModelPreset(id: "openai_whisper-large-v3-v20240930_turbo_632MB",
                          title: "Most accurate (recommended)",
                          detail: "Best with names, jargon and accents. About 630 MB."),
        SpeechModelPreset(id: "openai_whisper-small.en",
                          title: "Balanced",
                          detail: "Loads faster, slightly less accurate. English only. About 480 MB."),
        SpeechModelPreset(id: "openai_whisper-base.en",
                          title: "Fastest",
                          detail: "Smallest and quickest, but makes more mistakes. English only. About 150 MB."),
    ]

    /// A friendly name for a model, falling back to its raw name.
    static func title(for model: String) -> String {
        all.first { $0.id == model }?.title ?? model
    }
}

/// User settings, persisted in UserDefaults. (The Claude API key lives in the Keychain.)
@Observable
final class Preferences {
    static let defaultWhisperModel = "openai_whisper-large-v3-v20240930_turbo_632MB"

    private enum Key {
        static let isEnabled = "isEnabled"
        static let hotkeyTrigger = "hotkeyTrigger"
        static let cleanupMode = "cleanupMode"
        static let claudeModel = "claudeModel"
        static let whisperModel = "whisperModel"
        static let playSounds = "playSounds"
        static let showInDock = "showInDock"
        static let autoLoadModel = "autoLoadModel"
        static let speechEngine = "speechEngine"
        static let promptModeEnabled = "promptModeEnabled"
        static let promptHotkeyTrigger = "promptHotkeyTrigger"
        static let promptCustomCombo = "promptCustomCombo"
        static let promptEngine = "promptEngine"
        static let figmaClaudEnabled = "figmaClaudEnabled"
        static let claudePath = "claudePath"
        static let figmaModel = "figmaModel"
        static let figmaAllowedTools = "figmaAllowedTools"
        static let buildHotkeyEnabled = "buildHotkeyEnabled"
        static let copilotPath = "copilotPath"
        static let copilotModel = "copilotModel"
        static let localServerURL = "localServerURL"
        static let localServerKey = "localServerKey"
        static let localServerModel = "localServerModel"
        static let buildAgent = "buildAgent"
        static let buildCopilotModel = "buildCopilotModel"
        static let buildHotkeyTrigger = "buildHotkeyTrigger"
        static let buildCustomCombo = "buildCustomCombo"
        static let startSound = "startSound"
        static let stopSound = "stopSound"
        static let soundVolume = "soundVolume"
        static let addTrailingSpace = "addTrailingSpace"
        static let matchSurroundingText = "matchSurroundingText"
        static let shortPhraseFallback = "shortPhraseFallback"
        static let watchedApps = "watchedApps"
        static let customCombo = "customCombo"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: Key.isEnabled) } }
    var hotkeyTrigger: HotkeyTrigger { didSet { defaults.set(hotkeyTrigger.rawValue, forKey: Key.hotkeyTrigger) } }
    /// The recorded shortcut used when `hotkeyTrigger == .custom`.
    var customCombo: KeyCombo? {
        didSet { defaults.set(customCombo.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.customCombo) }
    }
    var cleanupMode: CleanupMode { didSet { defaults.set(cleanupMode.rawValue, forKey: Key.cleanupMode) } }
    var claudeModel: String { didSet { defaults.set(claudeModel, forKey: Key.claudeModel) } }
    var whisperModel: String { didSet { defaults.set(whisperModel, forKey: Key.whisperModel) } }
    var playSounds: Bool { didSet { defaults.set(playSounds, forKey: Key.playSounds) } }
    /// Also show a Dock icon (Burble always lives in the menu bar).
    var showInDock: Bool { didSet { defaults.set(showInDock, forKey: Key.showInDock) } }
    /// False after the user removes the model, so it isn't silently re-downloaded at launch.
    var autoLoadModel: Bool { didSet { defaults.set(autoLoadModel, forKey: Key.autoLoadModel) } }
    var speechEngine: SpeechEngineKind { didSet { defaults.set(speechEngine.rawValue, forKey: Key.speechEngine) } }

    // Prompt mode: a second hotkey that turns speech into a structured prompt.
    var promptModeEnabled: Bool { didSet { defaults.set(promptModeEnabled, forKey: Key.promptModeEnabled) } }
    var promptHotkeyTrigger: HotkeyTrigger {
        didSet { defaults.set(promptHotkeyTrigger.rawValue, forKey: Key.promptHotkeyTrigger) }
    }
    var promptCustomCombo: KeyCombo? {
        didSet { defaults.set(promptCustomCombo.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.promptCustomCombo) }
    }
    /// Which model writes the prompt (`.off` is not offered for prompt mode).
    var promptEngine: CleanupMode { didSet { defaults.set(promptEngine.rawValue, forKey: Key.promptEngine) } }

    // FigmaClaud: prompt mode in Figma can hand the prompt to Claude Code to build in the open file.
    var figmaClaudEnabled: Bool { didSet { defaults.set(figmaClaudEnabled, forKey: Key.figmaClaudEnabled) } }
    /// Path to the `claude` command-line tool; empty means "find it automatically".
    var claudePath: String { didSet { defaults.set(claudePath, forKey: Key.claudePath) } }
    /// Claude Code model alias ("sonnet", "opus", "haiku") or "" for its default.
    var figmaModel: String { didSet { defaults.set(figmaModel, forKey: Key.figmaModel) } }
    /// Comma-separated Claude Code permission rules, e.g. "mcp__figma-remote".
    var figmaAllowedTools: String { didSet { defaults.set(figmaAllowedTools, forKey: Key.figmaAllowedTools) } }
    // GitHub Copilot CLI (cleanup, prompt mode and Build).
    /// Path to `copilot`; empty means "find it automatically".
    var copilotPath: String { didSet { defaults.set(copilotPath, forKey: Key.copilotPath) } }
    /// Model for cleanup and prompts, e.g. "claude-haiku-4.5"; empty uses Copilot's default.
    var copilotModel: String { didSet { defaults.set(copilotModel, forKey: Key.copilotModel) } }

    // Local OpenAI-compatible server, e.g. Kobashi.
    var localServerURL: String { didSet { defaults.set(localServerURL, forKey: Key.localServerURL) } }
    var localServerKey: String { didSet { defaults.set(localServerKey, forKey: Key.localServerKey) } }
    var localServerModel: String { didSet { defaults.set(localServerModel, forKey: Key.localServerModel) } }

    /// Which agent runs Builds.
    var buildAgent: BuildAgent { didSet { defaults.set(buildAgent.rawValue, forKey: Key.buildAgent) } }
    /// Copilot model for Builds; empty uses Copilot's default.
    var buildCopilotModel: String { didSet { defaults.set(buildCopilotModel, forKey: Key.buildCopilotModel) } }

    /// A dedicated key for Build. When off, the prompt key asks "Build this in Figma?" instead.
    var buildHotkeyEnabled: Bool { didSet { defaults.set(buildHotkeyEnabled, forKey: Key.buildHotkeyEnabled) } }
    var buildHotkeyTrigger: HotkeyTrigger {
        didSet { defaults.set(buildHotkeyTrigger.rawValue, forKey: Key.buildHotkeyTrigger) }
    }
    var buildCustomCombo: KeyCombo? {
        didSet { defaults.set(buildCustomCombo.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.buildCustomCombo) }
    }
    var startSound: DictationSound { didSet { defaults.set(startSound.rawValue, forKey: Key.startSound) } }
    var stopSound: DictationSound { didSet { defaults.set(stopSound.rawValue, forKey: Key.stopSound) } }
    /// 0…1, applied to both cues.
    var soundVolume: Double { didSet { defaults.set(soundVolume, forKey: Key.soundVolume) } }
    var addTrailingSpace: Bool { didSet { defaults.set(addTrailingSpace, forKey: Key.addTrailingSpace) } }
    /// Fit dictation to the text around the cursor (case, trailing period, spaces).
    var matchSurroundingText: Bool { didSet { defaults.set(matchSurroundingText, forKey: Key.matchSurroundingText) } }
    /// In apps that don't share their text: treat 1–3 word dictations as edits (no capital, no period).
    var shortPhraseFallback: Bool { didSet { defaults.set(shortPhraseFallback, forKey: Key.shortPhraseFallback) } }
    var watchedApps: [WatchedApp] {
        didSet { defaults.set(try? JSONEncoder().encode(watchedApps), forKey: Key.watchedApps) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.isEnabled: true,
            Key.playSounds: true,
            Key.autoLoadModel: true,
            Key.promptModeEnabled: true,
            Key.figmaClaudEnabled: true,
            Key.soundVolume: DictationSound.defaultVolume,
            Key.addTrailingSpace: true,
            Key.matchSurroundingText: true,
            Key.shortPhraseFallback: true,
        ])
        isEnabled = defaults.bool(forKey: Key.isEnabled)
        hotkeyTrigger = defaults.string(forKey: Key.hotkeyTrigger).flatMap(HotkeyTrigger.init(rawValue:)) ?? .rightOption
        customCombo = defaults.data(forKey: Key.customCombo)
            .flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) }
        cleanupMode = defaults.string(forKey: Key.cleanupMode).flatMap(CleanupMode.init(rawValue:)) ?? .off
        claudeModel = defaults.string(forKey: Key.claudeModel) ?? ClaudeMessages.defaultModel
        whisperModel = defaults.string(forKey: Key.whisperModel) ?? Self.defaultWhisperModel
        playSounds = defaults.bool(forKey: Key.playSounds)
        showInDock = defaults.bool(forKey: Key.showInDock)
        autoLoadModel = defaults.bool(forKey: Key.autoLoadModel)
        speechEngine = defaults.string(forKey: Key.speechEngine).flatMap(SpeechEngineKind.init(rawValue:)) ?? .automatic
        promptModeEnabled = defaults.bool(forKey: Key.promptModeEnabled)
        // MacBook keyboards have no Right Control, so Right Command is the default second key.
        promptHotkeyTrigger = defaults.string(forKey: Key.promptHotkeyTrigger)
            .flatMap(HotkeyTrigger.init(rawValue:)) ?? .rightCommand
        promptCustomCombo = defaults.data(forKey: Key.promptCustomCombo)
            .flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) }
        let engine = defaults.string(forKey: Key.promptEngine).flatMap(CleanupMode.init(rawValue:)) ?? .claude
        promptEngine = engine == .off ? .claude : engine
        figmaClaudEnabled = defaults.bool(forKey: Key.figmaClaudEnabled)
        claudePath = defaults.string(forKey: Key.claudePath) ?? ""
        figmaModel = defaults.string(forKey: Key.figmaModel) ?? "sonnet"
        figmaAllowedTools = defaults.string(forKey: Key.figmaAllowedTools) ?? "mcp__figma-remote"
        buildHotkeyEnabled = defaults.bool(forKey: Key.buildHotkeyEnabled)
        copilotPath = defaults.string(forKey: Key.copilotPath) ?? ""
        copilotModel = defaults.string(forKey: Key.copilotModel) ?? ""
        localServerURL = defaults.string(forKey: Key.localServerURL) ?? OpenAIChat.defaultBaseURL
        localServerKey = defaults.string(forKey: Key.localServerKey) ?? OpenAIChat.defaultAPIKey
        localServerModel = defaults.string(forKey: Key.localServerModel) ?? ""
        buildAgent = defaults.string(forKey: Key.buildAgent).flatMap(BuildAgent.init(rawValue:)) ?? .claudeCode
        buildCopilotModel = defaults.string(forKey: Key.buildCopilotModel) ?? ""
        // Right Option and Right Command are taken by dictation and prompts, so default to a recorded shortcut.
        buildHotkeyTrigger = defaults.string(forKey: Key.buildHotkeyTrigger)
            .flatMap(HotkeyTrigger.init(rawValue:)) ?? .custom
        buildCustomCombo = defaults.data(forKey: Key.buildCustomCombo)
            .flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) }
        startSound = defaults.string(forKey: Key.startSound).flatMap(DictationSound.init(rawValue:)) ?? DictationSound.defaultStart
        stopSound = defaults.string(forKey: Key.stopSound).flatMap(DictationSound.init(rawValue:)) ?? DictationSound.defaultStop
        soundVolume = DictationSound.clampedVolume(defaults.double(forKey: Key.soundVolume))
        addTrailingSpace = defaults.bool(forKey: Key.addTrailingSpace)
        matchSurroundingText = defaults.bool(forKey: Key.matchSurroundingText)
        shortPhraseFallback = defaults.bool(forKey: Key.shortPhraseFallback)
        watchedApps = defaults.data(forKey: Key.watchedApps)
            .flatMap { try? JSONDecoder().decode([WatchedApp].self, from: $0) }
            ?? MeetingPolicy.defaultWatchedApps
    }
}
