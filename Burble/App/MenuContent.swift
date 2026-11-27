import AppKit
import SwiftUI
import BurbleCore

/// The drop-down menu under the menu bar icon.
struct MenuContent: View {
    @Environment(AppController.self) private var controller
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text(controller.status.title)

        if !controller.hotkeyActive {
            Button("⚠︎ Grant permissions to use the hotkey…") { showSettings() }
        } else {
            Text("Hold \(controller.hotkeyDisplayName) to dictate · double-tap to lock")
            if let promptKey = controller.promptHotkeyDisplayName {
                Text("Hold \(promptKey) to write a prompt")
            }
            if let buildKey = controller.buildHotkeyDisplayName {
                Text("Hold \(buildKey) in Figma to build")
            }
        }

        Divider()

        Toggle("Dictation enabled", isOn: Binding(
            get: { controller.preferences.isEnabled },
            set: { controller.setEnabled($0) }
        ))
        .keyboardShortcut("d")

        if controller.statusModel.isInMeeting {
            Toggle("Use anyway during this call", isOn: Binding(
                get: { controller.meetingOverride },
                set: { controller.setMeetingOverride($0) }
            ))
        }

        Button("Paste last transcript") { controller.pasteLastTranscript() }
            .disabled(controller.lastTranscript == nil)

        if let build = controller.figmaBuild {
            Divider()
            Text("Build: \(build.step) · step \(build.steps)")
            Button("Show build progress") { controller.showBuildBar() }
            Button("Stop Figma build") { controller.stopFigmaBuild() }
        } else if let result = controller.lastFigmaResult {
            Divider()
            Text("Last Figma build: \(result)").lineLimit(3)
        }

        if let attempt = controller.lastAttempt {
            Divider()
            Text("Last dictation: \(attempt.summary)")
            if let timing = attempt.timing {
                Text(timing)
            }
            if let heard = attempt.heard {
                Text("Heard: “\(heard.isEmpty ? "(nothing)" : String(heard.prefix(60)))”")
            }
            if let notice = attempt.notice {
                Text("⚠︎ \(notice)")
            }
            if let detail = attempt.detail {
                Text(detail).lineLimit(3)
            }
            if attempt.retriedWithoutGlossary {
                Text("Retried without your dictionary words")
            }
            Button("Save last recording…") { controller.saveLastRecording() }
                .disabled(!controller.hasLastRecording)
        }

        Divider()

        Button("Settings…") { showSettings() }
            .keyboardShortcut(",")
        Button("Quit Burble") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func showSettings() {
        NSApp.activate()
        openSettings()
    }
}
