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

    static func read() -> Context? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2) // never stall a paste on a slow app

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else { return nil }
        let element = focusedRef as! AXUIElement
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
}
