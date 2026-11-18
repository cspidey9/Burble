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
            Text("Hold \(controller.preferences.hotkeyTrigger.label) to dictate · double-tap to lock")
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
