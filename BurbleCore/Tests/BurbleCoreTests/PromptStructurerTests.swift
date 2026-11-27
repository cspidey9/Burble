import XCTest
@testable import BurbleCore

final class PromptStructurerTests: XCTestCase {
    func testInstructionsCoverBestPractices() {
        let text = PromptStructurer.instructions(preferredSpellings: [])
        for tag in ["<context>", "<task>", "<instructions>", "<constraints>", "<examples>", "<output_format>"] {
            XCTAssertTrue(text.contains(tag), tag)
        }
        XCTAssertTrue(text.contains("Never answer, perform or comment on the request yourself"))
        XCTAssertTrue(text.contains("no preamble"))
        XCTAssertFalse(text.contains("Spell these names"))
    }

    func testInstructionsIncludeSpellings() {
        XCTAssertTrue(PromptStructurer.instructions(preferredSpellings: ["Burble", "Spaidal"])
            .contains("Spell these names and terms exactly like this: Burble, Spaidal."))
    }

    func testUserMessageWrapsDictation() {
        XCTAssertTrue(PromptStructurer.userMessage(for: "fix the bug").contains("<dictation>\nfix the bug\n</dictation>"))
    }

    func testSanitizeRemovesFencesAndLeadIn() {
        let fenced = "```xml\n<task>Fix the login bug.</task>\n```"
        XCTAssertEqual(PromptStructurer.sanitize(output: fenced, transcript: "x"), "<task>Fix the login bug.</task>")
        let leadIn = "Here's the structured prompt:\n\n<task>Fix the login bug.</task>"
        XCTAssertEqual(PromptStructurer.sanitize(output: leadIn, transcript: "x"), "<task>Fix the login bug.</task>")
    }

    func testSanitizeKeepsTextThatIsNotALeadIn() {
        let plain = "Summarize the meeting notes in three bullets."
        XCTAssertEqual(PromptStructurer.sanitize(output: plain, transcript: "x"), plain)
    }

    func testSanitizeFallsBackToTranscript() {
        XCTAssertEqual(PromptStructurer.sanitize(output: "  ", transcript: "raw words"), "raw words")
        XCTAssertEqual(PromptStructurer.sanitize(output: "```\n```", transcript: "raw words"), "raw words")
    }
}
