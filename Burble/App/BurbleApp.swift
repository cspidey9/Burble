import SwiftUI
import BurbleCore

@main
struct BurbleApp: App {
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
