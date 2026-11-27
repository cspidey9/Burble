import XCTest
@testable import BurbleCore

final class StatusModelTests: XCTestCase {
    func testReadyWhenEnabledAndModelLoaded() {
        let model = StatusModel(isEnabled: true, modelReady: true)
        XCTAssertEqual(model.status, .idle)
        XCTAssertTrue(model.canStartDictation)
    }

    func testDisabledWins() {
        var model = StatusModel(isEnabled: false, modelReady: true)
        model.meetingChanged(to: "Microsoft Teams")
        XCTAssertEqual(model.status, .disabled)
        XCTAssertFalse(model.canStartDictation)
    }

    func testMeetingPausesAndOverrideResumes() {
        var model = StatusModel(isEnabled: true, modelReady: true)
        model.meetingChanged(to: "Microsoft Teams")
        XCTAssertEqual(model.status, .pausedForMeeting(appName: "Microsoft Teams"))
        XCTAssertFalse(model.canStartDictation)

        model.setMeetingOverride(true)
        XCTAssertEqual(model.status, .idle)
        XCTAssertTrue(model.canStartDictation)
    }

    func testOverrideClearsWhenMeetingEnds() {
        var model = StatusModel(isEnabled: true, modelReady: true)
        model.meetingChanged(to: "Microsoft Teams")
        model.setMeetingOverride(true)
        model.meetingChanged(to: nil)
        XCTAssertFalse(model.meetingOverride)
        model.meetingChanged(to: "Microsoft Teams")
        XCTAssertTrue(model.isPausedForMeeting) // next call pauses again
    }

    func testOverrideIgnoredOutsideMeeting() {
        var model = StatusModel(isEnabled: true, modelReady: true)
        model.setMeetingOverride(true)
        XCTAssertFalse(model.meetingOverride)
    }

    func testInFlightPhaseShownEvenIfMeetingStarts() {
        var model = StatusModel(isEnabled: true, modelReady: true, phase: .transcribing)
        model.meetingChanged(to: "Microsoft Teams")
        XCTAssertEqual(model.status, .transcribing)
        XCTAssertFalse(model.canStartDictation)
    }

    func testLoadingModel() {
        XCTAssertEqual(StatusModel(isEnabled: true, modelReady: false).status, .loadingModel)
    }
}

final class MeetingPolicyTests: XCTestCase {
    let watched = MeetingPolicy.defaultWatchedApps

    func testTeamsWithMicOpenIsAMeeting() {
        let procs = [AudioClientProcess(bundleID: "com.microsoft.teams2", isRunningInput: true)]
        XCTAssertEqual(MeetingPolicy.activeMeetingApp(processes: procs, watched: watched)?.name, "Microsoft Teams")
    }

    func testTeamsHelperProcessCounts() {
        let procs = [AudioClientProcess(bundleID: "com.microsoft.teams2.helper", isRunningInput: true)]
        XCTAssertNotNil(MeetingPolicy.activeMeetingApp(processes: procs, watched: watched))
    }

    func testTeamsOpenWithoutMicIsNotAMeeting() {
        let procs = [AudioClientProcess(bundleID: "com.microsoft.teams2", isRunningInput: false)]
        XCTAssertNil(MeetingPolicy.activeMeetingApp(processes: procs, watched: watched))
    }

    func testOtherAppsIgnoredAndPrefixMustBeAtDotBoundary() {
        let procs = [
            AudioClientProcess(bundleID: "us.zoom.xos", isRunningInput: true),
            AudioClientProcess(bundleID: "com.microsoft.teamsfoo", isRunningInput: true),
        ]
        XCTAssertNil(MeetingPolicy.activeMeetingApp(processes: procs, watched: watched))
    }

    func testAddingApp() {
        guard case let .added(list) = MeetingPolicy.adding(name: " Zoom ", bundleID: " us.zoom.xos ", to: watched) else {
            return XCTFail("expected added")
        }
        XCTAssertEqual(list.last, WatchedApp(name: "Zoom", bundleID: "us.zoom.xos"))
        XCTAssertEqual(list.count, watched.count + 1)
    }

    func testAddingAppFallsBackToBundleIDForName() {
        guard case let .added(list) = MeetingPolicy.adding(name: "", bundleID: "us.zoom.xos", to: []) else {
            return XCTFail("expected added")
        }
        XCTAssertEqual(list.first?.name, "us.zoom.xos")
    }

    func testAddingAppRejectsBadInput() {
        XCTAssertEqual(MeetingPolicy.adding(name: "x", bundleID: "  ", to: watched), .emptyBundleID)
        XCTAssertEqual(MeetingPolicy.adding(name: "x", bundleID: "zoom", to: watched), .invalidBundleID)
        XCTAssertEqual(MeetingPolicy.adding(name: "x", bundleID: "us zoom.xos", to: watched), .invalidBundleID)
        XCTAssertEqual(MeetingPolicy.adding(name: "x", bundleID: "COM.microsoft.TEAMS2", to: watched),
                       .alreadyWatched(name: "Microsoft Teams"))
    }

    func testCaseInsensitive() {
        let procs = [AudioClientProcess(bundleID: "COM.Microsoft.Teams2", isRunningInput: true)]
        XCTAssertNotNil(MeetingPolicy.activeMeetingApp(processes: procs, watched: watched))
    }
}
