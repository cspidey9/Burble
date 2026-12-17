import XCTest
@testable import BurbleCore

final class JSONExtractorTests: XCTestCase {
    func testPlainObject() {
        XCTAssertEqual(JSONExtractor.firstObject(in: #"{"a":1}"#)?["a"] as? Int, 1)
    }

    func testCodeFenceAndSurroundingText() {
        let reply = "Sure! Here it is:\n```json\n{\"task\": \"Build it.\", \"nested\": {\"x\": \"}\"}}\n```\nHope that helps."
        let object = JSONExtractor.firstObject(in: reply)
        XCTAssertEqual(object?["task"] as? String, "Build it.")
        XCTAssertEqual((object?["nested"] as? [String: Any])?["x"] as? String, "}")
    }

    func testSkipsInvalidBraceGroups() {
        XCTAssertEqual(JSONExtractor.firstObject(in: "use {curly} words, then {\"ok\": true}")?["ok"] as? Bool, true)
    }

    func testNoJSON() {
        XCTAssertNil(JSONExtractor.firstObject(in: "no json here"))
        XCTAssertThrowsError(try JSONExtractor.decode(StructuredPrompt.self, from: "nothing"))
    }

    func testDecodesStructuredPromptFromChattyReply() throws {
        let reply = """
        Here's the prompt:
        {"role":"","context":"","materials":[],"task":"Build a button.","instructions":["Make it blue."],"constraints":[],"examples":[],"output_format":""}
        """
        let prompt = try JSONExtractor.decode(StructuredPrompt.self, from: reply)
        XCTAssertEqual(prompt.task, "Build a button.")
        XCTAssertEqual(prompt.instructions, ["Make it blue."])
    }
}

final class TolerantDecodingTests: XCTestCase {
    func testMissingFieldsAreEmpty() throws {
        let prompt = try JSONExtractor.decode(StructuredPrompt.self, from: #"{"task":"Build it.","instructions":["A"]}"#)
        XCTAssertEqual(prompt.task, "Build it.")
        XCTAssertEqual(prompt.context, "")
        XCTAssertEqual(prompt.examples, [])
    }

    func testVariantsWithOnlyFaithful() throws {
        let variants = try JSONExtractor.decode(PromptVariants.self, from: #"{"faithful":{"task":"Build it."}}"#)
        XCTAssertEqual(variants.enhanced, variants.faithful)
        XCTAssertFalse(variants.enhancementHelps)
    }
}

final class OpenAIChatTests: XCTestCase {
    func testURLJoining() {
        XCTAssertEqual(OpenAIChat.url(base: "http://127.0.0.1:18925/v1/", path: "chat/completions")?.absoluteString,
                       "http://127.0.0.1:18925/v1/chat/completions")
        XCTAssertEqual(OpenAIChat.url(base: " http://localhost:1/v1 ", path: "models")?.absoluteString,
                       "http://localhost:1/v1/models")
    }

    func testRequestBody() throws {
        let data = try OpenAIChat.requestBody(model: "gpt-4.1", system: "sys", user: "hi")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "gpt-4.1")
        XCTAssertEqual(json["stream"] as? Bool, false)
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["role"] as? String }, ["system", "user"])
        let withoutModel = try XCTUnwrap(
            JSONSerialization.jsonObject(with: OpenAIChat.requestBody(model: "", system: "s", user: "u")) as? [String: Any])
        XCTAssertNil(withoutModel["model"])
    }

    func testParseTextAndErrors() throws {
        let ok = #"{"choices":[{"message":{"role":"assistant","content":"Hello there."}}]}"#
        XCTAssertEqual(try OpenAIChat.parseText(from: Data(ok.utf8)), "Hello there.")
        let parts = #"{"choices":[{"message":{"content":[{"type":"text","text":"A"},{"type":"text","text":"B"}]}}]}"#
        XCTAssertEqual(try OpenAIChat.parseText(from: Data(parts.utf8)), "AB")
        let error = #"{"error":{"message":"model not supported"}}"#
        XCTAssertThrowsError(try OpenAIChat.parseText(from: Data(error.utf8))) {
            XCTAssertEqual($0 as? OpenAIChat.ParseError, .api("model not supported"))
        }
        XCTAssertThrowsError(try OpenAIChat.parseText(from: Data(#"{"choices":[]}"#.utf8)))
    }

    func testParseModels() {
        let data = Data(#"{"object":"list","data":[{"id":"gpt-4.1"},{"id":"claude-sonnet-4.5"}]}"#.utf8)
        XCTAssertEqual(OpenAIChat.parseModels(from: data), ["claude-sonnet-4.5", "gpt-4.1"])
        XCTAssertEqual(OpenAIChat.parseModels(from: Data("nope".utf8)), [])
    }
}

final class CopilotCLITests: XCTestCase {
    func testTextArgumentsDenyTools() {
        let args = CopilotCLI.textArguments(prompt: "hi", model: "claude-haiku-4.5")
        XCTAssertEqual(Array(args.prefix(3)), ["-p", "hi", "-s"])
        XCTAssertTrue(args.contains("shell"))
        XCTAssertTrue(args.contains("write"))
        XCTAssertFalse(args.contains("--allow-tool"))
        XCTAssertFalse(args.contains("--allow-all-tools"))
        XCTAssertEqual(args.last, "claude-haiku-4.5")
        XCTAssertFalse(CopilotCLI.textArguments(prompt: "hi", model: "").contains("--model"))
    }

    func testPreflightOnCopilotIsReadOnly() {
        let link = FigmaLink(fileKey: "K", nodeID: "1:2", url: "u")
        let args = FigmaPreflight(prompt: "make a card", link: link, model: "",
                                  allowedTools: ["mcp__figma-remote"]).copilotArguments
        let allowed = zip(args, args.dropFirst()).filter { $0.0 == "--allow-tool" }.map(\.1)
        let denied = zip(args, args.dropFirst()).filter { $0.0 == "--deny-tool" }.map(\.1)
        XCTAssertTrue(allowed.contains("figma-remote(get_metadata)"))
        XCTAssertFalse(allowed.contains { $0.contains("use_figma") })
        XCTAssertTrue(denied.contains("figma-remote(use_figma)"))
        XCTAssertTrue(denied.contains("shell"))
        XCTAssertTrue(denied.contains("write"))
        XCTAssertTrue(args[1].contains("node_type"), "asks for the JSON answer")
    }

    func testBuildOnCopilotAllowsServersButNotShell() {
        let link = FigmaLink(fileKey: "K", nodeID: "1:2", url: "u")
        let plan = FigmaBuildPlan(prompt: "<task>Build.</task>", link: link, frameName: "Card", model: "gpt-5",
                                  allowedTools: ["mcp__figma-remote", "mcp__fluentui"])
        let args = plan.copilotArguments
        let allowed = zip(args, args.dropFirst()).filter { $0.0 == "--allow-tool" }.map(\.1)
        XCTAssertEqual(allowed, ["figma-remote", "fluentui"])
        XCTAssertTrue(args.contains("json"))
        XCTAssertTrue(args[1].contains("inside the frame “Card”"))
        XCTAssertTrue(args[1].hasSuffix("<task>Build.</task>"))
    }

    func testPreflightResultFromText() throws {
        let reply = "Checked it.\n{\"node_type\":\"FRAME\",\"node_name\":\"Card\",\"plan\":\"Add a button.\"}"
        let result = try FigmaPreflightResult.parse(text: reply)
        XCTAssertTrue(result.isFrame)
        XCTAssertEqual(result.nodeName, "Card")
        XCTAssertThrowsError(try FigmaPreflightResult.parse(text: "I couldn't access Figma."))
    }

    func testCopilotStreamEventsAreParsedByShape() {
        XCTAssertEqual(CopilotStreamEvent.parse(#"{"type":"tool.execution_start","data":{"toolName":"figma-remote-use_figma"}}"#),
                       [.toolUse(name: "figma-remote-use_figma", label: "Editing the canvas")])
        XCTAssertEqual(CopilotStreamEvent.parse(#"{"type":"assistant.message","data":{"content":"Added a button."}}"#),
                       [.text("Added a button.")])
        XCTAssertEqual(CopilotStreamEvent.parse(#"{"type":"tool.execution_complete","data":{"toolName":"x"}}"#), [])
        XCTAssertEqual(CopilotStreamEvent.parse(#"{"type":"session.started"}"#), [])
        XCTAssertEqual(CopilotStreamEvent.parse("not json"), [])
    }
}
