import Foundation

/// A start/stop cue, chosen from the sounds built into macOS
/// (/System/Library/Sounds), or none.
public enum DictationSound: String, CaseIterable, Codable, Identifiable, Sendable {
    case none
    case tink, pop, glass, ping, purr, bottle, morse, frog, funk, hero, blow, submarine, basso, sosumi

    public var id: String { rawValue }

    /// The macOS system sound name to load, or nil for `.none`.
    public var systemSoundName: String? {
        self == .none ? nil : rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }

    public var label: String {
        switch self {
        case .none: return "None"
        case .tink: return "Tink (subtle)"
        case .pop: return "Pop (subtle)"
        default: return systemSoundName ?? rawValue
        }
    }

    public static let defaultStart: DictationSound = .tink
    public static let defaultStop: DictationSound = .pop

    /// Clamps a stored volume to 0…1, falling back to the default for bad values.
    public static func clampedVolume(_ value: Double) -> Double {
        guard value.isFinite else { return defaultVolume }
        return min(1, max(0, value))
    }

    public static let defaultVolume = 0.6
}
