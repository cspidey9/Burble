import AppKit
import SwiftUI
import BurbleCore

/// Applies the Dock setting at launch and opens Settings when the Dock icon is clicked.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if AppController.shared.preferences.showInDock {
            NSApplication.shared.setActivationPolicy(.regular)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppController.shared.openSettingsWindow() }
        return true
    }
}

@main
struct BurbleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let controller = AppController.shared

    init() {
        controller.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
                .environment(controller)
        } label: {
            Image(systemName: controller.status.symbolName)
                .accessibilityLabel("Burble: \(controller.status.title)")
        }

        Settings {
            SettingsView()
                .environment(controller)
        }
    }
}
