import AppKit
import SwiftUI
import BurbleCore

/// "Click to record" control. Captures either modifiers + a key (⌃⌥Space) or a
/// modifier-only chord (hold ⌃⌥, then let go). Esc cancels.
struct ShortcutRecorder: View {
    @Binding var combo: KeyCombo?
    /// Lets the owner pause the live hotkey while recording.
    var onRecordingChange: (Bool) -> Void = { _ in }

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var heldModifiers: KeyModifiers = []
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Shortcut")
                Spacer()
                Button(action: toggleRecording) {
                    Text(buttonTitle)
                        .monospaced()
                        .frame(minWidth: 150)
                }
                .buttonStyle(.bordered)
                .tint(isRecording ? .accentColor : nil)
                if combo != nil, !isRecording {
                    Button {
                        combo = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Clear shortcut")
                }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.orange)
            } else if isRecording {
                Text("Press your shortcut, e.g. ⌃⌥Space. Or hold two modifier keys like ⌃⌥ and let go. Esc cancels.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if combo == nil {
                Text("No shortcut set yet. Click the button to record one.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private var buttonTitle: String {
        if isRecording {
            return heldModifiers.isEmpty ? "Type shortcut…" : heldModifiers.symbols + "…"
        }
        return combo?.displayString ?? "Click to record"
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        message = nil
        heldModifiers = []
        isRecording = true
        onRecordingChange(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handle(event)
            return nil // swallow while recording
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        heldModifiers = []
        if isRecording {
            isRecording = false
            onRecordingChange(false)
        }
    }

    private func handle(_ event: NSEvent) {
        let modifiers = KeyModifiers(nsFlags: event.modifierFlags)
        switch event.type {
        case .keyDown:
            if event.keyCode == 53, modifiers.subtracting(.function).isEmpty { // Esc
                message = nil
                stopRecording()
                return
            }
            let name = KeyCodes.name(for: event.keyCode)
                ?? event.characters(byApplyingModifiers: [])?.uppercased()
                ?? "Key \(event.keyCode)"
            finish(KeyCombo(keyCode: event.keyCode, keyName: name, modifiers: modifiers))
        case .flagsChanged:
            if modifiers.isEmpty {
                // All modifiers released without a key: a modifier-only chord.
                if !heldModifiers.isEmpty {
                    finish(KeyCombo(keyCode: nil, keyName: nil, modifiers: heldModifiers))
                }
            } else {
                heldModifiers.formUnion(modifiers)
            }
        default:
            break
        }
    }

    private func finish(_ candidate: KeyCombo) {
        if let problem = candidate.validationMessage {
            message = problem
            heldModifiers = []
            return // keep listening for another try
        }
        combo = candidate
        message = nil
        stopRecording()
    }
}
