import XCTest
@testable import BurbleCore

final class BuildRecordTests: XCTestCase {
    func makeRecord(frame: String = "Copilot pane", started: Date = Date(timeIntervalSince1970: 1000)) -> BuildRecord {
        BuildRecord(startedAt: started, frameName: frame, fileKey: "K", nodeID: "1:2",
                    url: "https://www.figma.com/design/K/x?node-id=1-2",
                    prompt: "<task>\nBuild out the Van Arsdel Spring Launch 2027 table.\n</task>",
                    plan: "Add a table.", model: "opus")
    }

    func testMenuSummaryIsShortAndUsesFirstSentence() {
        var record = makeRecord()
        record.finish(.succeeded, message: "In the Copilot pane, I replaced the placeholder with the prompt. Then more.",
                      at: Date(timeIntervalSince1970: 1099))
        let summary = record.menuSummary(maxLength: 45)
        XCTAssertTrue(summary.hasPrefix("✓ In the Copilot pane, I replaced"))
        XCTAssertTrue(summary.hasSuffix("…"))
        XCTAssertLessThanOrEqual(summary.count, 47)
        XCTAssertEqual(record.duration, 99)
    }

    func testRunningAndStoppedSummaries() {
        var record = makeRecord()
        record.addStep("Reading the file")
        record.addStep("Editing the canvas")
        XCTAssertEqual(record.menuSummary(), "Building in “Copilot pane” · step 2")
        XCTAssertEqual(record.currentStep, "Editing the canvas")
        record.finish(.stopped, message: "Stopped.")
        XCTAssertEqual(record.menuSummary(), "■ Stopped in Copilot pane")
    }

    func testPromptPreviewStripsTags() {
        XCTAssertEqual(makeRecord().promptPreview(), "Build out the Van Arsdel Spring Launch 2027 table.")
    }

    func testHistoryKeepsNewestFirstWithLimitAndUpdatesInPlace() {
        var list: [BuildRecord] = []
        for i in 0..<35 {
            list = BuildHistory.upserting(makeRecord(started: Date(timeIntervalSince1970: Double(i))), into: list)
        }
        XCTAssertEqual(list.count, BuildHistory.limit)
        XCTAssertEqual(list.first?.startedAt, Date(timeIntervalSince1970: 34))

        var updated = list[3]
        updated.finish(.succeeded, message: "Done.")
        list = BuildHistory.upserting(updated, into: list)
        XCTAssertEqual(list.count, BuildHistory.limit)
        XCTAssertEqual(list[3].status, .succeeded)
    }

    func testInterruptedRunsAreMarkedStopped() {
        let fixed = BuildHistory.markingInterrupted([makeRecord()])
        XCTAssertEqual(fixed.first?.status, .stopped)
        XCTAssertNotNil(fixed.first?.finishedAt)
    }

    func testCodableRoundTrip() throws {
        var record = makeRecord()
        record.addStep("Reading the file", at: Date(timeIntervalSince1970: 1001))
        let data = try JSONEncoder().encode(record)
        XCTAssertEqual(try JSONDecoder().decode(BuildRecord.self, from: data), record)
    }
}
