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
