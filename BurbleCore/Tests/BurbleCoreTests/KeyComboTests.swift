import XCTest
@testable import BurbleCore

final class KeyComboTests: XCTestCase {
    let space: UInt16 = 49
    let dKey: UInt16 = 2

    var ctrlOptSpace: KeyCombo { KeyCombo(keyCode: space, keyName: "Space", modifiers: [.control, .option]) }

    func testDisplayString() {
        XCTAssertEqual(ctrlOptSpace.displayString, "⌃⌥Space")
        XCTAssertEqual(KeyCombo(keyCode: nil, keyName: nil, modifiers: [.command, .control]).displayString, "⌃⌘")
        XCTAssertEqual(KeyCombo(keyCode: 96, keyName: "F5", modifiers: [.function]).displayString, "fn F5")
    }

    func testValidation() {
        XCTAssertEqual(ctrlOptSpace.validation, .valid)
        XCTAssertEqual(KeyCombo(keyCode: dKey, keyName: "D", modifiers: []).validation, .needsModifier)
        XCTAssertEqual(KeyCombo(keyCode: dKey, keyName: "D", modifiers: [.shift]).validation, .needsModifier)
        XCTAssertEqual(KeyCombo(keyCode: 123, keyName: "←", modifiers: [.function]).validation, .needsModifier)
        XCTAssertEqual(KeyCombo(keyCode: 96, keyName: "F5", modifiers: []).validation, .valid)
        XCTAssertEqual(KeyCombo(keyCode: space, keyName: "Space", modifiers: [.command]).validation, .reserved)
        XCTAssertEqual(KeyCombo(keyCode: space, keyName: "Space", modifiers: [.command, .shift]).validation, .valid)
        XCTAssertEqual(KeyCombo(keyCode: nil, keyName: nil, modifiers: [.option]).validation, .needsTwoModifiers)
        XCTAssertEqual(KeyCombo(keyCode: nil, keyName: nil, modifiers: [.option, .control]).validation, .valid)
        XCTAssertNil(ctrlOptSpace.validationMessage)
    }

    func testCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(ctrlOptSpace)
        XCTAssertEqual(try JSONDecoder().decode(KeyCombo.self, from: data), ctrlOptSpace)
    }

    // MARK: Tracker, key combo

    func testHoldKeyComboPressesAndReleasesAndSwallowsKey() {
        var t = ComboTracker(combo: ctrlOptSpace)
        XCTAssertEqual(t.flagsChanged([.control]), .ignore)
        XCTAssertEqual(t.flagsChanged([.control, .option]), .ignore)
        XCTAssertEqual(t.keyDown(space, modifiers: [.control, .option], isRepeat: false),
                       .init(transition: .pressed, swallow: true))
        XCTAssertEqual(t.keyDown(space, modifiers: [.control, .option], isRepeat: true),
                       .init(transition: .none, swallow: true))
        XCTAssertEqual(t.keyUp(space), .init(transition: .released, swallow: true))
        XCTAssertFalse(t.isActive)
    }

    func testWrongModifiersDoNotTriggerAndPassThrough() {
        var t = ComboTracker(combo: ctrlOptSpace)
        XCTAssertEqual(t.keyDown(space, modifiers: [.control], isRepeat: false), .ignore)
        XCTAssertEqual(t.keyDown(space, modifiers: [.control, .option, .command], isRepeat: false), .ignore)
        XCTAssertEqual(t.keyDown(dKey, modifiers: [.control, .option], isRepeat: false), .ignore)
        XCTAssertEqual(t.keyUp(space), .ignore)
    }

    func testReleasingModifierEndsHold() {
        var t = ComboTracker(combo: ctrlOptSpace)
        _ = t.keyDown(space, modifiers: [.control, .option], isRepeat: false)
        XCTAssertEqual(t.flagsChanged([.control]), .init(transition: .released, swallow: false))
        XCTAssertEqual(t.keyUp(space), .ignore) // already released
    }

    // MARK: Tracker, modifier-only chord

    func testModifierOnlyChord() {
        var t = ComboTracker(combo: KeyCombo(keyCode: nil, keyName: nil, modifiers: [.control, .option]))
        XCTAssertEqual(t.flagsChanged([.control]), .ignore)
        XCTAssertEqual(t.flagsChanged([.control, .option]), .init(transition: .pressed, swallow: false))
        XCTAssertEqual(t.flagsChanged([.control, .option, .command]), .init(transition: .released, swallow: false))
        XCTAssertEqual(t.flagsChanged([.control, .option]), .init(transition: .pressed, swallow: false))
        XCTAssertEqual(t.flagsChanged([]), .init(transition: .released, swallow: false))
    }

    func testTrackerDrivesDoubleTapLockViaGesture() {
        var t = ComboTracker(combo: ctrlOptSpace)
        var g = HotkeyGesture()
        func feed(_ d: ComboTracker.Decision, at time: TimeInterval) -> [HotkeyAction] {
            switch d.transition {
            case .pressed: return g.keyDown(at: time)
            case .released: return g.keyUp(at: time)
            case .none: return []
            }
        }
        let mods: KeyModifiers = [.control, .option]
        XCTAssertEqual(feed(t.keyDown(space, modifiers: mods, isRepeat: false), at: 0), [.startRecording])
        XCTAssertEqual(feed(t.keyUp(space), at: 0.1), [])
        XCTAssertEqual(feed(t.keyDown(space, modifiers: mods, isRepeat: false), at: 0.2), [.lockedOn])
        XCTAssertEqual(feed(t.keyUp(space), at: 0.3), [])
        XCTAssertEqual(feed(t.keyDown(space, modifiers: mods, isRepeat: false), at: 10), [.stopAndTranscribe])
    }
}
