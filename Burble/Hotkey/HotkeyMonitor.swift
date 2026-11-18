import AppKit
import BurbleCore

/// Watches the dictation key system-wide with a listen-only CGEventTap and
/// feeds key-down / key-up into `HotkeyGesture`, which decides hold vs.
/// double-tap. Listen-only means Burble never blocks or alters your typing.
@MainActor
final class HotkeyMonitor {
    var trigger: HotkeyTrigger = .rightOption {
        didSet { resetGesture() }
    }
    var onAction: ((HotkeyAction) -> Void)?

    private var gesture = HotkeyGesture()
    private var isDown = false
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tickWork: DispatchWorkItem?

    var isRunning: Bool { tap != nil }

    /// Returns false when macOS has not granted Accessibility / Input Monitoring yet.
    func start() -> Bool {
        if tap != nil { return true }
        let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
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
        isDown = false
        tickWork?.cancel()
        tickWork = nil
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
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

    private func emit(_ actions: [HotkeyAction]) {
        for action in actions { onAction?(action) }
        scheduleTick()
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

/// C callback for the event tap. The tap's run loop source is on the main run
/// loop, so this always runs on the main thread.
private func hotkeyTapCallback(proxy: CGEventTapProxy,
                               type: CGEventType,
                               event: CGEvent,
                               refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let refcon {
        let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
        MainActor.assumeIsolated {
            monitor.handle(type: type, event: event)
        }
    }
    return Unmanaged.passUnretained(event)
}
