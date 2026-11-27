import XCTest
@testable import BurbleCore

final class CleanupTests: XCTestCase {
    func testInstructionsIncludeSpellings() {
        let text = CleanupPrompt.instructions(preferredSpellings: ["Siobhan", "Kubernetes"])
        XCTAssertTrue(text.contains("Use these exact spellings: Siobhan, Kubernetes."))
        XCTAssertFalse(CleanupPrompt.instructions(preferredSpellings: []).contains("exact spellings"))
    }

    func testSanitizeStripsQuotesAndTags() {
        XCTAssertEqual(CleanupPrompt.sanitize(output: "\"Hello there.\"", original: "hello there"), "Hello there.")
        XCTAssertEqual(CleanupPrompt.sanitize(output: "<transcript>\nHi.\n</transcript>", original: "hi"), "Hi.")
    }

    func testSanitizeStripsModelPreamble() {
        let original = "add a show in dock setting"
        XCTAssertEqual(CleanupPrompt.sanitize(output: "Sure, here is the cleaned text:\n\nAdd a show in Dock setting.",
                                              original: original),
                       "Add a show in Dock setting.")
        XCTAssertEqual(CleanupPrompt.sanitize(output: "Here's the cleaned-up transcript: Add a show in Dock setting.",
                                              original: original),
                       "Add a show in Dock setting.")
        XCTAssertEqual(CleanupPrompt.sanitize(output: "Corrected text:\nAdd a show in Dock setting.", original: original),
                       "Add a show in Dock setting.")
    }

    func testSanitizeKeepsDictatedLeadIns() {
        // Not about "the text", so it's the speaker's own words.
        XCTAssertEqual(CleanupPrompt.sanitize(output: "Here's the plan: we ship Monday.",
                                              original: "here's the plan we ship monday"),
                       "Here's the plan: we ship Monday.")
        // The speaker really said it.
        XCTAssertEqual(CleanupPrompt.sanitize(output: "Here is the text: hello.",
                                              original: "here is the text: hello"),
                       "Here is the text: hello.")
    }

    func testSanitizeFallsBackOnEmptyOrRunawayOutput() {
        XCTAssertEqual(CleanupPrompt.sanitize(output: "  ", original: "raw"), "raw")
        let essay = String(repeating: "Here is a long answer. ", count: 20)
        XCTAssertEqual(CleanupPrompt.sanitize(output: essay, original: "short note"), "short note")
    }

    func testRequestBodyForHaikuDisablesThinking() throws {
        let data = try ClaudeMessages.requestBody(model: "claude-haiku-5-5", system: "sys", userText: "hi")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "claude-haiku-5-5")
        XCTAssertEqual(json["system"] as? String, "sys")
        XCTAssertEqual((json["thinking"] as? [String: Any])?["type"] as? String, "disabled")
        XCTAssertEqual((json["output_config"] as? [String: Any])?["effort"] as? String, "low")
        XCTAssertNil(json["temperature"])
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["content"] as? String, "hi")
    }

    func testRequestBodyWithSchemaAddsStructuredOutputFormat() throws {
        let data = try ClaudeMessages.requestBody(model: "claude-haiku-5-5", system: "s", userText: "u",
                                                  effort: "medium", jsonSchema: PromptStructurer.jsonSchema())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let config = try XCTUnwrap(json["output_config"] as? [String: Any])
        XCTAssertEqual(config["effort"] as? String, "medium")
        let format = try XCTUnwrap(config["format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        XCTAssertNotNil(format["schema"] as? [String: Any])
    }

    func testRequestBodyForOpusLeavesThinkingAdaptive() throws {
        let data = try ClaudeMessages.requestBody(model: "claude-opus-5-5", system: "s", userText: "u")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["thinking"])
    }

    func testParseTextSkipsThinkingBlocks() throws {
        let response = """
        {"type":"message","stop_reason":"end_turn","content":[
          {"type":"thinking","thinking":""},
          {"type":"text","text":"The meeting is at 4 p.m."}
        ]}
        """
        XCTAssertEqual(try ClaudeMessages.parseText(from: Data(response.utf8)), "The meeting is at 4 p.m.")
    }

    func testParseRefusalAndErrors() {
        let refusal = #"{"type":"message","stop_reason":"refusal","content":[]}"#
        XCTAssertThrowsError(try ClaudeMessages.parseText(from: Data(refusal.utf8))) {
            XCTAssertEqual($0 as? ClaudeMessages.ParseError, .refused)
        }
        let error = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
        XCTAssertThrowsError(try ClaudeMessages.parseText(from: Data(error.utf8))) {
            XCTAssertEqual($0 as? ClaudeMessages.ParseError, .api("invalid x-api-key"))
        }
        XCTAssertEqual(ClaudeMessages.errorMessage(from: Data(error.utf8)), "invalid x-api-key")
    }

    func testTimeoutFires() async {
        do {
            _ = try await withTimeout(seconds: 0.05) { () async throws -> String in
                try await Task.sleep(nanoseconds: 2_000_000_000)
                return "late"
            }
            XCTFail("expected timeout")
        } catch {
            XCTAssertTrue(error is TimeoutError)
        }
    }

    func testTimeoutPassesThroughFastResult() async throws {
        let value = try await withTimeout(seconds: 1) { "fast" }
        XCTAssertEqual(value, "fast")
    }

    func testSilenceDetectionAndHallucinationFilter() {
        XCTAssertTrue(AudioAnalysis.isLikelySilence([Float](repeating: 0, count: 16_000)))
        XCTAssertTrue(AudioAnalysis.isLikelySilence([Float](repeating: 0.5, count: 1_000))) // too short
        XCTAssertFalse(AudioAnalysis.isLikelySilence([Float](repeating: 0.1, count: 16_000)))
        XCTAssertEqual(TranscriptFilter.clean(" Thank you. "), "")
        XCTAssertEqual(TranscriptFilter.clean(" Thank you for the update. "), "Thank you for the update.")
    }
}
