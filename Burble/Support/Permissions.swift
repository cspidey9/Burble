import AppKit
import AVFoundation
import ApplicationServices
import CoreGraphics

/// The three macOS privacy permissions Burble needs.
enum Permissions {
    struct Snapshot: Equatable {
        var microphone: Bool
        var accessibility: Bool
        var inputMonitoring: Bool

        var allGranted: Bool { microphone && accessibility && inputMonitoring }
    }

    static func snapshot() -> Snapshot {
        Snapshot(
            microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            accessibility: AXIsProcessTrusted(),
            inputMonitoring: CGPreflightListenEventAccess()
        )
    }

    static func requestMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    /// Shows the system "allow Burble to control your computer" prompt.
    /// Needed to paste (simulated ⌘V) into other apps.
    static func promptAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Needed to see the dictation key while other apps are focused.
    static func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
    }

    enum Pane: String {
        case microphone = "Privacy_Microphone"
        case accessibility = "Privacy_Accessibility"
        case inputMonitoring = "Privacy_ListenEvent"
    }

    static func openSettings(_ pane: Pane) {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)")!
        NSWorkspace.shared.open(url)
    }
}
