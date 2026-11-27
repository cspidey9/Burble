import XCTest
@testable import BurbleCore

final class VocabularyTests: XCTestCase {
    func testRuleReplacesWholeWordsCaseInsensitively() {
        let rules = [ReplacementRule(heard: "burble app", written: "Burble")]
        XCTAssertEqual(
            VocabularyProcessor.applyRules(rules, to: "I love the Burble App so much"),
            "I love the Burble so much"
        )
    }

    func testRuleDoesNotMatchInsideWords() {
        let rules = [ReplacementRule(heard: "cat", written: "dog")]
        XCTAssertEqual(VocabularyProcessor.applyRules(rules, to: "concatenate cat."), "concatenate dog.")
    }

    func testRuleMatchesAcrossExtraWhitespace() {
        let rules = [ReplacementRule(heard: "pull request", written: "PR")]
        XCTAssertEqual(VocabularyProcessor.applyRules(rules, to: "open a pull\n request"), "open a PR")
    }

    func testLongerRulesApplyFirst() {
        let rules = [
            ReplacementRule(heard: "new york", written: "NY"),
            ReplacementRule(heard: "new york city", written: "NYC"),
        ]
        XCTAssertEqual(VocabularyProcessor.applyRules(rules, to: "new york city and new york"), "NYC and NY")
    }

    func testReplacementTextIsLiteral() {
        let rules = [ReplacementRule(heard: "dollar", written: "$1 \\o/")]
        XCTAssertEqual(VocabularyProcessor.applyRules(rules, to: "one dollar"), "one $1 \\o/")
    }

    func testSpecialCharactersInPhrase() {
        let rules = [ReplacementRule(heard: "c++", written: "C++")]
        XCTAssertEqual(VocabularyProcessor.applyRules(rules, to: "I write c++ daily"), "I write C++ daily")
    }

    func testTermCasingIsFixed() {
        let vocab = Vocabulary(terms: ["Kubernetes", "Siobhan"])
        XCTAssertEqual(
            VocabularyProcessor.process("ask siobhan about KUBERNETES", vocabulary: vocab),
            "ask Siobhan about Kubernetes"
        )
    }

    func testPreferredSpellingsDeduplicateAndIncludeRuleOutputs() {
        let vocab = Vocabulary(
            terms: ["Kubernetes", " kubernetes ", "", "Siobhan"],
            rules: [ReplacementRule(heard: "burble app", written: "Burble")]
        )
        XCTAssertEqual(vocab.preferredSpellings, ["Kubernetes", "Siobhan", "Burble"])
    }

    func testPromptBuilder() {
        XCTAssertNil(PromptBuilder.whisperPrompt(for: Vocabulary()))
        let vocab = Vocabulary(terms: ["Kubernetes", "Siobhan"])
        XCTAssertEqual(PromptBuilder.whisperPrompt(for: vocab), "Kubernetes, Siobhan.")
    }

    func testPromptEchoIsRemoved() {
        XCTAssertEqual(TranscriptFilter.removePromptEcho("Glossary: Description goes here.", prompt: nil),
                       "Description goes here.")
        XCTAssertEqual(TranscriptFilter.removePromptEcho("Spaidal, Burble. Send the notes", prompt: "Spaidal, Burble."),
                       "Send the notes")
        XCTAssertEqual(TranscriptFilter.removePromptEcho("spaidal, burble send the notes", prompt: "Spaidal, Burble."),
                       "send the notes")
        XCTAssertEqual(TranscriptFilter.removePromptEcho("Ask Spaidal about Burble.", prompt: "Spaidal, Burble."),
                       "Ask Spaidal about Burble.")
        XCTAssertEqual(TranscriptFilter.removePromptEcho("Spaidal, Burble.", prompt: "Spaidal, Burble."), "")
        // One-word prompt: the speaker may simply have started with that word.
        XCTAssertEqual(TranscriptFilter.removePromptEcho("Spaidal is here.", prompt: "Spaidal."), "Spaidal is here.")
    }

    func testPromptBuilderRespectsLengthLimit() {
        let terms = (0..<200).map { "Term\($0)" }
        let prompt = PromptBuilder.whisperPrompt(for: Vocabulary(terms: terms), maxCharacters: 60)!
        XCTAssertLessThanOrEqual(prompt.count, 60)
        XCTAssertTrue(prompt.hasPrefix("Term0, Term1"))
        XCTAssertTrue(prompt.hasSuffix("."))
    }
}
