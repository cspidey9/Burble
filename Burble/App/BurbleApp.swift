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
            MenuBarIcon(status: controller.status)
                .accessibilityLabel("Burble: \(controller.status.title)")
        }

        Settings {
            SettingsView()
                .environment(controller)
        }
    }
}

/// The menu bar icon: the app icon's speech bubble and bars (a template image, so it
/// adapts to light and dark menu bars). States that need a specific signal keep a symbol.
struct MenuBarIcon: View {
    let status: DictationStatus

    var body: some View {
        switch status {
        case .idle:
            Image("MenuBarIcon").renderingMode(.template)
        case .recording:
            Image("MenuBarIconActive").renderingMode(.template)
        default:
            Image(systemName: status.symbolName)
        }
    }
}
