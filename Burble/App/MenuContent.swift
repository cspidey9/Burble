import AppKit
import SwiftUI
import BurbleCore

/// The drop-down menu under the menu bar icon. Kept short: details live in submenus
/// and in Settings, so long build messages never make the menu wide.
struct MenuContent: View {
    @Environment(AppController.self) private var controller
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text(controller.status.title)

        if !controller.hotkeyActive {
            Button("⚠︎ Grant permissions to use the hotkey…") { showSettings() }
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

        buildSection

        Divider()

        Menu("Shortcuts") {
            Text("Hold \(controller.hotkeyDisplayName) to dictate · double-tap to lock")
            if let promptKey = controller.promptHotkeyDisplayName {
                Text("Hold \(promptKey) to write a prompt")
            }
            if let buildKey = controller.buildHotkeyDisplayName {
                Text("Hold \(buildKey) in Figma to build")
            }
            Divider()
            Button("Change shortcuts…") {
                controller.settingsTab = .general
                showSettings()
            }
        }

        if let attempt = controller.lastAttempt {
            Menu("Last dictation") {
                Text(attempt.summary)
                if let timing = attempt.timing { Text(timing) }
                if let heard = attempt.heard {
                    Text("Heard: “\(heard.isEmpty ? "(nothing)" : String(heard.prefix(50)))”")
                }
                if let notice = attempt.notice { Text("⚠︎ \(notice)") }
                if let detail = attempt.detail { Text(String(detail.prefix(80))) }
                if attempt.retriedWithoutGlossary { Text("Retried without your dictionary words") }
                if let surrounding = attempt.surroundingText { Text(surrounding) }
                Divider()
                Button("Save last recording…") { controller.saveLastRecording() }
                    .disabled(!controller.hasLastRecording)
            }
        }

        Divider()

        Button("Settings…") {
            controller.settingsTab = .general
            showSettings()
        }
        .keyboardShortcut(",")
        Button("Quit Burble") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// One short, clickable line about Build; opens Settings › Build › History.
    @ViewBuilder private var buildSection: some View {
        if let running = controller.buildHistory.running {
            Divider()
            Button("🔨 " + running.menuSummary()) { openBuildHistory() }
            Button("Show build progress") { controller.showBuildBar() }
            Button("Stop build") { controller.stopFigmaBuild() }
        } else if let latest = controller.buildHistory.latest {
            Divider()
            Button("Last build: " + latest.menuSummary()) { openBuildHistory() }
        } else if let issue = controller.lastFigmaResult {
            Divider()
            Button("Build: " + BuildRecordSummary.short(issue)) { openBuildHistory() }
        }
    }

    private func openBuildHistory() {
        controller.prepareBuildHistory()
        showSettings()
    }

    private func showSettings() {
        NSApp.activate()
        openSettings()
    }
}

/// Shortens free-form build messages for the menu.
enum BuildRecordSummary {
    static func short(_ text: String, maxLength: Int = 45) -> String {
        text.count > maxLength ? String(text.prefix(maxLength - 1)) + "…" : text
    }
}
