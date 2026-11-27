import AppKit
import BurbleCore

/// Watches the dictation key system-wide with a CGEventTap and feeds presses
/// and releases into `HotkeyGesture`, which decides hold vs. double-tap.
///
/// Two kinds of trigger:
/// - Preset modifier keys (Right ⌥ etc.): observed only, never blocked.
/// - A custom shortcut (e.g. ⌃⌥Space): its key events are swallowed so the
///   key doesn't also type into the focused app. Every other event passes
///   through untouched.
@MainActor
final class HotkeyMonitor {
    var trigger: HotkeyTrigger = .rightOption {
        didSet { resetGesture() }
    }
    var customCombo: KeyCombo? {
        didSet {
            comboTracker = customCombo.map(ComboTracker.init(combo:))
            resetGesture()
        }
    }
    /// While true (e.g. the Settings shortcut recorder is listening), nothing triggers.
    var isPaused = false {
        didSet { if isPaused { resetGesture() } }
    }
    /// Turned off when this binding isn't in use (e.g. prompt mode disabled).
    var isEnabled = true {
        didSet { if !isEnabled { resetGesture() } }
    }
    var onAction: ((HotkeyAction) -> Void)?
    /// While set, sees every key press first; returning true swallows it.
    /// Used for ⌥1 / ⌥2 / ⌥Space while prompt mode offers Faithful vs. Enhanced.
    var keyInterceptor: ((UInt16, KeyModifiers) -> Bool)?

    private var gesture = HotkeyGesture()
    private var comboTracker: ComboTracker?
    private var isDown = false
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tickWork: DispatchWorkItem?

    var isRunning: Bool { tap != nil }

    /// Returns false when macOS has not granted Accessibility yet.
    func start() -> Bool {
        if tap != nil { return true }
        let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: hotkeyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.runLoopSource = source
        return true
    }

    func resetGesture() {
        gesture.reset()
        comboTracker?.reset()
        isDown = false
        tickWork?.cancel()
        tickWork = nil
    }

    /// Returns true to swallow the event.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        if type == .keyDown, let keyInterceptor {
            let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            if keyInterceptor(code, KeyModifiers(cgFlags: event.flags)) { return true }
        }
        guard isEnabled, !isPaused else { return false }
        if trigger == .custom {
            return handleCustom(type: type, event: event)
        }
        handlePreset(type: type, event: event)
        return false
    }

    private func handlePreset(type: CGEventType, event: CGEvent) {
        switch type {
        case .flagsChanged:
            guard event.getIntegerValueField(.keyboardEventKeycode) == trigger.keyCode else { return }
            let down = trigger.isPressed(in: event.flags)
            guard down != isDown else { return }
            isDown = down
            let now = ProcessInfo.processInfo.systemUptime
            emit(down ? gesture.keyDown(at: now) : gesture.keyUp(at: now))
        case .keyDown:
            // Any real key while the trigger is involved means "keyboard shortcut",
            // not dictation (e.g. ⌥+E for an accent).
            if gesture.isRecording { emit(gesture.otherKeyPressed()) }
        default:
            break
        }
    }

    private func handleCustom(type: CGEventType, event: CGEvent) -> Bool {
        guard var tracker = comboTracker, customCombo?.validation == .valid else { return false }
        let modifiers = KeyModifiers(cgFlags: event.flags)
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))

        let decision: ComboTracker.Decision
        switch type {
        case .flagsChanged:
            decision = tracker.flagsChanged(modifiers)
        case .keyDown:
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            decision = tracker.keyDown(code, modifiers: modifiers, isRepeat: isRepeat)
            if decision == .ignore, gesture.isRecording {
                emit(gesture.otherKeyPressed())
            }
        case .keyUp:
            decision = tracker.keyUp(code)
        default:
            return false
        }
        comboTracker = tracker

        let now = ProcessInfo.processInfo.systemUptime
        switch decision.transition {
        case .pressed: emit(gesture.keyDown(at: now))
        case .released: emit(gesture.keyUp(at: now))
        case .none: break
        }
        return decision.swallow
    }

    private func emit(_ actions: [HotkeyAction]) {
        scheduleTick()
        guard !actions.isEmpty else { return }
        // Run actions after the tap callback returns: starting the microphone can
        // take a moment, and a slow callback makes macOS disable the tap.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                for action in actions { self?.onAction?(action) }
            }
        }
    }

    /// The gesture needs a nudge when the double-tap window expires.
    private func scheduleTick() {
        tickWork?.cancel()
        tickWork = nil
        guard let deadline = gesture.nextDeadline else { return }
        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime) + 0.01
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.emit(self.gesture.tick(at: ProcessInfo.processInfo.systemUptime))
            }
        }
        tickWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

extension KeyModifiers {
    init(cgFlags flags: CGEventFlags) {
        var m: KeyModifiers = []
        if flags.contains(.maskControl) { m.insert(.control) }
        if flags.contains(.maskAlternate) { m.insert(.option) }
        if flags.contains(.maskShift) { m.insert(.shift) }
        if flags.contains(.maskCommand) { m.insert(.command) }
        if flags.contains(.maskSecondaryFn) { m.insert(.function) }
        self = m
    }

    init(nsFlags flags: NSEvent.ModifierFlags) {
        var m: KeyModifiers = []
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.function) { m.insert(.function) }
        self = m
    }
}

/// C callback for the event tap. The tap's run loop source is on the main run
/// loop, so this always runs on the main thread. Returning nil swallows the event.
private func hotkeyTapCallback(proxy: CGEventTapProxy,
                               type: CGEventType,
                               event: CGEvent,
                               refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
    let swallow = MainActor.assumeIsolated {
        monitor.handle(type: type, event: event)
    }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
