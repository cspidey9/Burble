import Foundation

/// Where a single dictation is in the pipeline.
public enum PipelinePhase: Equatable, Sendable {
    case idle
    case recording
    case transcribing
    case cleaning
}

/// What the menu bar shows.
public enum DictationStatus: Equatable, Sendable {
    case disabled
    case loadingModel
    case idle
    case recording
    case transcribing
    case cleaning
    case pausedForMeeting(appName: String)
    case error(String)
    /// Idle for dictation, while a FigmaClaud build runs in the background.
    case building(String)

    public var title: String {
        switch self {
        case .disabled: return "Dictation off"
        case .loadingModel: return "Loading speech model…"
        case .idle: return "Ready"
        case .recording: return "Listening…"
        case .transcribing: return "Transcribing…"
        case .cleaning: return "Polishing…"
        case let .pausedForMeeting(appName): return "Paused: \(appName) call"
        case let .error(message): return "Error: \(message)"
        case let .building(step): return "FigmaClaud: \(step)…"
        }
    }

    /// SF Symbol for the menu bar icon.
    public var symbolName: String {
        switch self {
        case .disabled: return "mic.slash"
        case .loadingModel: return "arrow.down.circle"
        case .idle: return "waveform"
        case .recording: return "waveform.circle.fill"
        case .transcribing, .cleaning: return "ellipsis.circle"
        case .pausedForMeeting: return "phone.badge.waveform"
        case .error: return "exclamationmark.triangle"
        case .building: return "hammer"
        }
    }
}

/// All the inputs that decide whether dictation may run, and what to show.
public struct StatusModel: Equatable, Sendable {
    public var isEnabled: Bool
    public var modelReady: Bool
    public var phase: PipelinePhase
    /// Display name of the meeting app currently using the mic, if any.
    public private(set) var meetingAppName: String?
    /// "Use anyway during this meeting". Cleared automatically when the call ends.
    public private(set) var meetingOverride: Bool
    public var lastError: String?

    public init(isEnabled: Bool = true,
                modelReady: Bool = false,
                phase: PipelinePhase = .idle,
                meetingAppName: String? = nil,
                meetingOverride: Bool = false,
                lastError: String? = nil) {
        self.isEnabled = isEnabled
        self.modelReady = modelReady
        self.phase = phase
        self.meetingAppName = meetingAppName
        self.meetingOverride = meetingOverride
        self.lastError = lastError
    }

    public var isPausedForMeeting: Bool {
        meetingAppName != nil && !meetingOverride
    }

    public var isInMeeting: Bool { meetingAppName != nil }

    public var canStartDictation: Bool {
        isEnabled && modelReady && !isPausedForMeeting && phase == .idle
    }

    public var status: DictationStatus {
        if !isEnabled { return .disabled }
        switch phase {
        case .recording: return .recording
        case .transcribing: return .transcribing
        case .cleaning: return .cleaning
        case .idle: break
        }
        if isPausedForMeeting, let name = meetingAppName { return .pausedForMeeting(appName: name) }
        if let lastError { return .error(lastError) }
        if !modelReady { return .loadingModel }
        return .idle
    }

    /// Call when the meeting detector reports a change.
    public mutating func meetingChanged(to appName: String?) {
        if appName == nil { meetingOverride = false }
        meetingAppName = appName
    }

    /// Manual override: only meaningful while a meeting is active.
    public mutating func setMeetingOverride(_ on: Bool) {
        meetingOverride = on && meetingAppName != nil
    }
}
