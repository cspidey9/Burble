import XCTest
@testable import BurbleCore

final class HotkeyGestureTests: XCTestCase {
    var gesture = HotkeyGesture(config: HotkeyGestureConfig(tapMaxDuration: 0.25, doubleTapWindow: 0.35))

    func testHoldThenReleaseTranscribes() {
        XCTAssertEqual(gesture.keyDown(at: 0), [.startRecording])
        XCTAssertEqual(gesture.keyUp(at: 1.2), [.stopAndTranscribe])
        XCTAssertFalse(gesture.isRecording)
    }

    func testSingleTapIsDiscardedAfterWindow() throws {
        XCTAssertEqual(gesture.keyDown(at: 0), [.startRecording])
        XCTAssertEqual(gesture.keyUp(at: 0.1), [])
        XCTAssertEqual(try XCTUnwrap(gesture.nextDeadline), 0.45, accuracy: 1e-9)
        XCTAssertEqual(gesture.tick(at: 0.3), [])
        XCTAssertEqual(gesture.tick(at: 0.5), [.cancelRecording])
        XCTAssertNil(gesture.nextDeadline)
    }

    func testDoubleTapLocksAndNextPressStops() {
        XCTAssertEqual(gesture.keyDown(at: 0), [.startRecording])
        XCTAssertEqual(gesture.keyUp(at: 0.1), [])
        XCTAssertEqual(gesture.keyDown(at: 0.3), [.lockedOn])
        XCTAssertEqual(gesture.keyUp(at: 0.4), [])
        XCTAssertTrue(gesture.isRecording)
        XCTAssertEqual(gesture.tick(at: 5), [])          // no deadline while locked
        XCTAssertEqual(gesture.keyDown(at: 30), [.stopAndTranscribe])
        XCTAssertEqual(gesture.keyUp(at: 30.1), [])
        XCTAssertEqual(gesture.keyDown(at: 31), [.startRecording]) // back to normal
    }

    func testLateSecondPressWithoutTickStartsFresh() {
        _ = gesture.keyDown(at: 0)
        _ = gesture.keyUp(at: 0.1)
        XCTAssertEqual(gesture.keyDown(at: 2), [.cancelRecording, .startRecording])
    }

    func testOtherKeyWhileHoldingCancels() {
        _ = gesture.keyDown(at: 0)
        XCTAssertEqual(gesture.otherKeyPressed(), [.cancelRecording])
        XCTAssertEqual(gesture.keyUp(at: 1), [])
        XCTAssertEqual(gesture.keyDown(at: 2), [.startRecording])
    }

    func testOtherKeyWhileLockedIsIgnored() {
        _ = gesture.keyDown(at: 0)
        _ = gesture.keyUp(at: 0.1)
        _ = gesture.keyDown(at: 0.2)
        _ = gesture.keyUp(at: 0.3)
        XCTAssertEqual(gesture.otherKeyPressed(), [])
        XCTAssertTrue(gesture.isRecording)
    }
}
