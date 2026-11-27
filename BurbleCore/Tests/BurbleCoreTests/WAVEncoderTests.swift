import XCTest
@testable import BurbleCore

final class WAVEncoderTests: XCTestCase {
    func testHeaderAndSize() {
        let data = WAVEncoder.encode([0, 0.5, -0.5, 1, -1], sampleRate: 16_000)
        XCTAssertEqual(data.count, 44 + 5 * 2)
        XCTAssertEqual(String(decoding: data[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: data[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: data[36..<40], as: UTF8.self), "data")
        let rate = data[24..<28].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        XCTAssertEqual(rate, 16_000)
    }

    func testSamplesAreClampedAndNaNSafe() {
        let data = WAVEncoder.encode([2, .nan])
        let first = Int16(bitPattern: UInt16(data[44]) | UInt16(data[45]) << 8)
        let second = Int16(bitPattern: UInt16(data[46]) | UInt16(data[47]) << 8)
        XCTAssertEqual(first, Int16.max)
        XCTAssertEqual(second, 0)
    }
}
