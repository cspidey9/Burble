import XCTest
@testable import BurbleCore

final class DictationSoundTests: XCTestCase {
    func testSystemSoundNames() {
        XCTAssertNil(DictationSound.none.systemSoundName)
        XCTAssertEqual(DictationSound.tink.systemSoundName, "Tink")
        XCTAssertEqual(DictationSound.submarine.systemSoundName, "Submarine")
    }

    func testEverySoundExceptNoneHasAName() {
        for sound in DictationSound.allCases where sound != .none {
            XCTAssertNotNil(sound.systemSoundName, "\(sound)")
        }
    }

    func testVolumeClamping() {
        XCTAssertEqual(DictationSound.clampedVolume(-1), 0)
        XCTAssertEqual(DictationSound.clampedVolume(2), 1)
        XCTAssertEqual(DictationSound.clampedVolume(0.3), 0.3)
        XCTAssertEqual(DictationSound.clampedVolume(.nan), DictationSound.defaultVolume)
    }
}
