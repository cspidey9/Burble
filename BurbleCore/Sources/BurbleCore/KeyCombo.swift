import Foundation

/// Modifier keys, independent of AppKit / CoreGraphics flag types.
public struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let shift = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)
    /// Fn / Globe. macOS also sets this automatically for arrow and F-keys.
    public static let function = KeyModifiers(rawValue: 1 << 4)

    public var count: Int { rawValue.nonzeroBitCount }

    /// Apple's standard order: fn ⌃ ⌥ ⇧ ⌘.
    public var symbols: String {
        var s = ""
        if contains(.function) { s += "fn " }
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

/// A user-recorded dictation shortcut: either modifiers + one key (⌃⌥Space)
/// or a modifier-only chord (⌃⌥).
public struct KeyCombo: Codable, Hashable, Sendable {
    /// Virtual key code, or nil for a modifier-only chord.
    public var keyCode: UInt16?
    /// Human-readable key name captured when recording ("Space", "D", "F5").
    public var keyName: String?
    public var modifiers: KeyModifiers

    public init(keyCode: UInt16?, keyName: String?, modifiers: KeyModifiers) {
        self.keyCode = keyCode
        self.keyName = keyName
        self.modifiers = modifiers
    }

    public var isModifierOnly: Bool { keyCode == nil }

    public var displayString: String {
        let mods = modifiers.symbols
        guard let keyName else { return mods.trimmingCharacters(in: .whitespaces) }
        return mods + keyName
    }

    public enum Validation: Equatable, Sendable {
        case valid
        /// A plain key (or ⇧+key) would type characters while you hold it.
        case needsModifier
        /// One modifier on its own is too easy to hit; use the preset keys for that.
        case needsTwoModifiers
        /// Clashes with a common system shortcut (⌘Q, ⌘Space, ⌘V…).
        case reserved
    }

    public var validation: Validation {
        guard let code = keyCode else {
            return modifiers.count >= 2 ? .valid : .needsTwoModifiers
        }
        if KeyCodes.functionKeys.contains(code) { return .valid }
        let meaningful = modifiers.subtracting(.function)
        if meaningful.isEmpty || meaningful == [.shift] { return .needsModifier }
        if meaningful == [.command] && KeyCodes.reservedWithCommand.contains(code) { return .reserved }
        return .valid
    }

    public var validationMessage: String? {
        switch validation {
        case .valid: return nil
        case .needsModifier: return "Add a modifier (⌃, ⌥ or ⌘) so the shortcut doesn't type a character."
        case .needsTwoModifiers: return "Modifier-only shortcuts need at least two keys, like ⌃⌥. For a single key, pick one of the preset keys instead."
        case .reserved: return "That shortcut is used by macOS. Try another one."
        }
    }
}

public enum KeyCodes {
    /// F1–F20.
    public static let functionKeys: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
        105, 107, 113, 106, 64, 79, 80, 90,
    ]

    /// ⌘ + these are common system/app shortcuts: A, Z, X, C, V, Q, W, Tab, Space.
    static let reservedWithCommand: Set<UInt16> = [0, 6, 7, 8, 9, 12, 13, 48, 49]

    private static let names: [UInt16: String] = [
        49: "Space", 36: "↩", 76: "⌤", 48: "⇥", 51: "⌫", 117: "⌦", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    /// Names for keys that don't produce a printable character.
    public static func name(for code: UInt16) -> String? { names[code] }
}

/// Turns key events into press / release of a `KeyCombo`, and says which events
/// to swallow so the shortcut's key never reaches the focused app.
public struct ComboTracker: Sendable {
    public enum Transition: Equatable, Sendable { case none, pressed, released }

    public struct Decision: Equatable, Sendable {
        public var transition: Transition
        public var swallow: Bool

        public static let ignore = Decision(transition: .none, swallow: false)
    }

    public let combo: KeyCombo
    public private(set) var isActive = false

    public init(combo: KeyCombo) {
        self.combo = combo
    }

    public mutating func flagsChanged(_ modifiers: KeyModifiers) -> Decision {
        if combo.isModifierOnly {
            let match = modifiers == combo.modifiers
            guard match != isActive else { return .ignore }
            isActive = match
            return Decision(transition: match ? .pressed : .released, swallow: false)
        }
        // Letting go of a required modifier while the key is still down ends the hold.
        if isActive && !modifiers.isSuperset(of: combo.modifiers) {
            isActive = false
            return Decision(transition: .released, swallow: false)
        }
        return .ignore
    }

    public mutating func keyDown(_ code: UInt16, modifiers: KeyModifiers, isRepeat: Bool) -> Decision {
        guard let key = combo.keyCode, code == key else { return .ignore }
        if isActive { return Decision(transition: .none, swallow: true) } // auto-repeat while held
        guard !isRepeat, modifiers == combo.modifiers else { return .ignore }
        isActive = true
        return Decision(transition: .pressed, swallow: true)
    }

    public mutating func keyUp(_ code: UInt16) -> Decision {
        guard let key = combo.keyCode, code == key, isActive else { return .ignore }
        isActive = false
        return Decision(transition: .released, swallow: true)
    }

    public mutating func reset() {
        isActive = false
    }
}
