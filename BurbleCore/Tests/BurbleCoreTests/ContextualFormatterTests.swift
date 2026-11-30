import XCTest
@testable import BurbleCore

final class ContextualFormatterTests: XCTestCase {
    func adjust(_ text: String, _ before: String, _ after: String,
                preserve: [String] = [], trailingSpace: Bool = true) -> String {
        ContextualFormatter.adjust(text, before: before, after: after, preserve: preserve,
                                   trailingSpaceAtEnd: trailingSpace)
    }

    func testReplacingAWordMidSentence() {
        // The user's example: select a word inside a sentence and dictate "design".
        XCTAssertEqual(adjust("Design.", "I haven't had time to ", " a revised flavor of this yet."), "design")
    }

    func testInsertingAtCursorMidSentenceAddsSpaces() {
        XCTAssertEqual(adjust("Quick.", "The", "brown fox"), " quick ")
    }

    func testStartOfFieldKeepsCapitalAndPeriod() {
        XCTAssertEqual(adjust("Hello there.", "", ""), "Hello there. ")
        XCTAssertEqual(adjust("Hello there.", "", "", trailingSpace: false), "Hello there.")
    }

    func testAfterSentenceEndCapitalizes() {
        XCTAssertEqual(adjust("next steps are clear.", "That's done. ", ""), "Next steps are clear. ")
        XCTAssertEqual(adjust("next", "Done.", ""), " Next ")
    }

    func testNewLineAndBulletStartNewSentence() {
        XCTAssertEqual(adjust("buy milk.", "Shopping:\n", ""), "Buy milk. ")
        XCTAssertEqual(adjust("buy milk", "- ", ""), "Buy milk ")
    }

    func testEndOfUnfinishedSentenceKeepsPeriod() {
        XCTAssertEqual(adjust("Home.", "I want to go", ""), " home. ")
    }

    func testPunctuationAfterCursorRemovesOurs() {
        XCTAssertEqual(adjust("Cat.", "the ", ", which sat"), "cat")
        XCTAssertEqual(adjust("Done!", "it's ", "."), "done")
    }

    func testKeepsIAcronymsInnerCapsAndDictionaryWords() {
        XCTAssertEqual(adjust("I think so", "and ", " too"), "I think so")
        XCTAssertEqual(adjust("API changes", "the ", " shipped"), "API changes")
        XCTAssertEqual(adjust("iPhone app", "the ", " is"), "iPhone app")
        XCTAssertEqual(adjust("Burble works", "and ", " well", preserve: ["Burble"]), "Burble works")
        XCTAssertEqual(adjust("Sarah said", "and ", " hi"), "sarah said")
    }

    func testOpeningQuoteOrParenthesisIsTransparent() {
        XCTAssertEqual(adjust("Maybe.", "and (", ")"), "maybe")
        XCTAssertEqual(adjust("yes.", "He said. “", "”"), "Yes.")
    }

    func testEllipsisIsKept() {
        XCTAssertEqual(adjust("And then...", "so ", " we left"), "and then...")
    }

    func testShortPhraseFallback() {
        XCTAssertEqual(ContextualFormatter.shortPhraseFallback("To run."), "to run")
        XCTAssertEqual(ContextualFormatter.shortPhraseFallback("Design."), "design")
        XCTAssertEqual(ContextualFormatter.shortPhraseFallback("  Next steps  "), "next steps")
        XCTAssertEqual(ContextualFormatter.shortPhraseFallback("I agree."), "I agree")
        XCTAssertEqual(ContextualFormatter.shortPhraseFallback("API docs."), "API docs")
        XCTAssertEqual(ContextualFormatter.shortPhraseFallback("Burble app.", preserve: ["Burble"]), "Burble app")
        XCTAssertEqual(ContextualFormatter.shortPhraseFallback("And then..."), "and then...")
        XCTAssertNil(ContextualFormatter.shortPhraseFallback("Sounds good!"))
        XCTAssertNil(ContextualFormatter.shortPhraseFallback("Can you?"))
        XCTAssertNil(ContextualFormatter.shortPhraseFallback("This is four words."))
        XCTAssertNil(ContextualFormatter.shortPhraseFallback("   "))
    }

    func testEmptyTextUnchanged() {
        XCTAssertEqual(adjust("  ", "a ", "b"), "  ")
    }
}
