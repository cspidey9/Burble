import ApplicationServices
import Foundation

/// The text just before and after the cursor (or selection) in the focused text field
/// of whatever app is in front, read through the Accessibility API.
/// Returns nil when the app doesn't expose its text (common in web and Electron apps).
enum FocusedTextContext {
    struct Context {
        var before: String
        var after: String
    }

    /// How much surrounding text to look at; only the edges matter.
    private static let window = 200

    /// Chromium browsers build their accessibility tree only for "enhanced UI" clients.
    private static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser",
        "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
    ]

    /// Electron apps (Claude, Slack, VS Code…) and Chromium browsers expose their text only when an
    /// accessibility client asks for it. Call this when dictation starts so the text is ready to read
    /// by the time it ends. Harmless for native apps, which simply ignore the request.
    static func prepare(pid: pid_t, bundleID: String?) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        _ = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if let bundleID, chromiumBrowsers.contains(bundleID) {
            _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    static func read() -> Context? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2) // never stall a paste on a slow app

        guard let element = focusedElement(system: system) else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.2)

        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let value = valueRef as? String else { return nil }

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &range) else { return nil }

        // Accessibility ranges count UTF-16 units, so slice with NSString.
        let text = value as NSString
        let start = max(0, min(range.location, text.length))
        let end = max(start, min(range.location + range.length, text.length))
        let beforeStart = max(0, start - window)
        let afterEnd = min(text.length, end + window)
        return Context(before: text.substring(with: NSRange(location: beforeStart, length: start - beforeStart)),
                       after: text.substring(with: NSRange(location: end, length: afterEnd - end)))
    }

    /// The focused element, asked system-wide first, then via the frontmost app
    /// (some Chromium-based apps only answer the second way).
    private static func focusedElement(system: AXUIElement) -> AXUIElement? {
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
           let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() {
            return (ref as! AXUIElement)
        }
        var appRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &appRef) == .success,
              let appRef, CFGetTypeID(appRef) == AXUIElementGetTypeID() else { return nil }
        let app = appRef as! AXUIElement
        AXUIElementSetMessagingTimeout(app, 0.2)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        return (focused as! AXUIElement)
    }
}
