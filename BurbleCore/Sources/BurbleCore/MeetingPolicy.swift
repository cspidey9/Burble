import Foundation

/// One process that CoreAudio reports as an audio client.
public struct AudioClientProcess: Equatable, Sendable {
    public var bundleID: String
    public var isRunningInput: Bool

    public init(bundleID: String, isRunningInput: Bool) {
        self.bundleID = bundleID
        self.isRunningInput = isRunningInput
    }
}

/// An app whose live call should pause dictation.
public struct WatchedApp: Codable, Hashable, Identifiable, Sendable {
    public var name: String
    public var bundleID: String
    public var id: String { bundleID }

    public init(name: String, bundleID: String) {
        self.name = name
        self.bundleID = bundleID
    }
}

public enum MeetingPolicy {
    public static let defaultWatchedApps: [WatchedApp] = [
        WatchedApp(name: "Microsoft Teams", bundleID: "com.microsoft.teams2"),
        WatchedApp(name: "Microsoft Teams (classic)", bundleID: "com.microsoft.teams"),
    ]

    /// Common call apps offered as one-click additions in Settings.
    public static let suggestedApps: [WatchedApp] = [
        WatchedApp(name: "Zoom", bundleID: "us.zoom.xos"),
        WatchedApp(name: "Slack (huddles)", bundleID: "com.tinyspeck.slackmacgap"),
        WatchedApp(name: "Webex", bundleID: "Cisco-Systems.Spark"),
        WatchedApp(name: "FaceTime", bundleID: "com.apple.FaceTime"),
        WatchedApp(name: "Discord", bundleID: "com.hnc.Discord"),
    ]

    public enum AddResult: Equatable, Sendable {
        case added([WatchedApp])
        case emptyBundleID
        case invalidBundleID
        case alreadyWatched(name: String)
    }

    /// Validates and appends an app. Bundle IDs are compared case-insensitively;
    /// a blank name falls back to the bundle ID.
    public static func adding(name: String, bundleID: String, to list: [WatchedApp]) -> AddResult {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return .emptyBundleID }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        guard id.contains("."), id.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return .invalidBundleID }
        if let existing = list.first(where: { $0.bundleID.caseInsensitiveCompare(id) == .orderedSame }) {
            return .alreadyWatched(name: existing.name)
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return .added(list + [WatchedApp(name: trimmedName.isEmpty ? id : trimmedName, bundleID: id)])
    }

    /// The first watched app that currently has the microphone open.
    ///
    /// Matching includes helper processes: the new Teams captures audio from a
    /// helper whose bundle ID extends the main one (`com.microsoft.teams2.*`).
    public static func activeMeetingApp(processes: [AudioClientProcess],
                                        watched: [WatchedApp]) -> WatchedApp? {
        let liveInputs = processes.filter(\.isRunningInput).map { $0.bundleID.lowercased() }
        guard !liveInputs.isEmpty else { return nil }
        return watched.first { app in
            let target = app.bundleID.lowercased()
            return liveInputs.contains { $0 == target || $0.hasPrefix(target + ".") }
        }
    }
}
