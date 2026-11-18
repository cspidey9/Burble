import Foundation

/// What the app should do in response to the dictation key.
public enum HotkeyAction: Equatable, Sendable {
    /// Begin recording immediately (on the first key-down).
    case startRecording
    /// Recording is now locked on (double-tap); keep recording after release.
    case lockedOn
    /// Stop recording and transcribe what was captured.
    case stopAndTranscribe
    /// Stop recording and throw the audio away (stray tap, interrupted chord).
    case cancelRecording
}

public struct HotkeyGestureConfig: Equatable, Sendable {
    /// A press shorter than this counts as a tap rather than a hold.
    public var tapMaxDuration: TimeInterval
    /// How long after a tap's release a second press still counts as a double-tap.
    public var doubleTapWindow: TimeInterval

    public init(tapMaxDuration: TimeInterval = 0.25, doubleTapWindow: TimeInterval = 0.35) {
        self.tapMaxDuration = tapMaxDuration
        self.doubleTapWindow = doubleTapWindow
    }
}

/// Turns raw key-down / key-up events into dictation actions.
///
/// - Hold: recording runs while the key is down; release transcribes.
/// - Double-tap: locks recording on; the next press stops and transcribes.
/// - A single short tap that is not followed by a second one is discarded.
/// - Pressing any other key while holding (e.g. typing ⌥+E) cancels.
///
/// Pure value type: the caller supplies timestamps and calls `tick(at:)` when
/// `nextDeadline` passes, which makes the timing logic fully testable.
public struct HotkeyGesture: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case idle
        case holding(downAt: TimeInterval)
        case awaitingSecondTap(deadline: TimeInterval)
        case locked(secondPressDown: Bool)
        case waitingForRelease
    }

    public var config: HotkeyGestureConfig
    private(set) var state: State = .idle

    public init(config: HotkeyGestureConfig = HotkeyGestureConfig()) {
        self.config = config
    }

    /// When the caller should call `tick(at:)` next, if at all.
    public var nextDeadline: TimeInterval? {
        if case let .awaitingSecondTap(deadline) = state { return deadline }
        return nil
    }

    public var isRecording: Bool {
        switch state {
        case .holding, .awaitingSecondTap, .locked: return true
        case .idle, .waitingForRelease: return false
        }
    }

    public mutating func keyDown(at time: TimeInterval) -> [HotkeyAction] {
        switch state {
        case .idle:
            state = .holding(downAt: time)
            return [.startRecording]
        case .holding:
            return [] // duplicate down; ignore
        case let .awaitingSecondTap(deadline):
            if time <= deadline {
                state = .locked(secondPressDown: true)
                return [.lockedOn]
            }
            // The deadline passed without a tick: drop the stray tap, start fresh.
            state = .holding(downAt: time)
            return [.cancelRecording, .startRecording]
        case .locked:
            state = .waitingForRelease
            return [.stopAndTranscribe]
        case .waitingForRelease:
            return []
        }
    }

    public mutating func keyUp(at time: TimeInterval) -> [HotkeyAction] {
        switch state {
        case let .holding(downAt):
            if time - downAt <= config.tapMaxDuration {
                state = .awaitingSecondTap(deadline: time + config.doubleTapWindow)
                return []
            }
            state = .idle
            return [.stopAndTranscribe]
        case .locked(secondPressDown: true):
            state = .locked(secondPressDown: false)
            return []
        case .waitingForRelease:
            state = .idle
            return []
        case .idle, .awaitingSecondTap, .locked(secondPressDown: false):
            return []
        }
    }

    public mutating func tick(at time: TimeInterval) -> [HotkeyAction] {
        if case let .awaitingSecondTap(deadline) = state, time > deadline {
            state = .idle
            return [.cancelRecording]
        }
        return []
    }

    /// Another key was pressed. While holding or between taps this means the
    /// user is typing a shortcut, not dictating, so the recording is dropped.
    public mutating func otherKeyPressed() -> [HotkeyAction] {
        switch state {
        case .holding:
            state = .waitingForRelease
            return [.cancelRecording]
        case .awaitingSecondTap:
            state = .idle
            return [.cancelRecording]
        case .idle, .locked, .waitingForRelease:
            return []
        }
    }

    /// Force back to idle (e.g. dictation got disabled mid-recording).
    public mutating func reset() {
        state = .idle
    }
}
