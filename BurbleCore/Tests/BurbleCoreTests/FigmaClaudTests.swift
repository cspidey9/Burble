import XCTest
@testable import BurbleCore

final class FigmaClaudTests: XCTestCase {
    func testParsesDesignLinkWithNode() throws {
        let link = try XCTUnwrap(FigmaLink.parse("https://www.figma.com/design/AbC123xyz/Burble-UI?node-id=12-34&t=x"))
        XCTAssertEqual(link.fileKey, "AbC123xyz")
        XCTAssertEqual(link.nodeID, "12:34")
    }

    func testParsesFileAndBranchLinks() throws {
        XCTAssertEqual(FigmaLink.parse("https://figma.com/file/Key9/Name")?.fileKey, "Key9")
        XCTAssertNil(FigmaLink.parse("https://figma.com/file/Key9/Name")?.nodeID)
        XCTAssertEqual(FigmaLink.parse("https://www.figma.com/design/Main1/branch/Br4nch/Name")?.fileKey, "Br4nch")
    }

    func testRejectsNonFigmaText() {
        XCTAssertNil(FigmaLink.parse("hello"))
        XCTAssertNil(FigmaLink.parse("https://example.com/design/abc/x"))
        XCTAssertNil(FigmaLink.parse("https://www.figma.com/files/recent"))
    }

    func testArgumentsAndSystemPrompt() throws {
        let link = FigmaLink(fileKey: "Key1", nodeID: "1:2", url: "u")
        let plan = FigmaBuildPlan(prompt: "<task>Build a settings screen.</task>", link: link, model: "sonnet")
        let args = plan.arguments
        XCTAssertEqual(Array(args.prefix(2)), ["-p", "<task>Build a settings screen.</task>"])
        XCTAssertTrue(args.contains("stream-json"))
        XCTAssertTrue(args.contains("--verbose"))
        XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "--model")) + 1], "sonnet")
        XCTAssertEqual(args[try XCTUnwrap(args.firstIndex(of: "--allowedTools")) + 1], "mcp__figma-remote")
        XCTAssertTrue(args[try XCTUnwrap(args.firstIndex(of: "--disallowedTools")) + 1].contains("Bash"))
        XCTAssertTrue(plan.systemPrompt.contains("Figma file key Key1"))
        XCTAssertTrue(plan.systemPrompt.contains("node 1:2"))
        XCTAssertFalse(FigmaBuildPlan(prompt: "x", link: link, model: "").arguments.contains("--model"))
    }

    func testEnvironmentRemovesAPIKeysAndExtendsPath() {
        let env = FigmaBuildPlan.environment(from: ["ANTHROPIC_API_KEY": "sk", "PATH": "/usr/bin:/bin", "HOME": "/Users/c"],
                                             home: "/Users/c")
        XCTAssertNil(env["ANTHROPIC_API_KEY"])
        XCTAssertEqual(env["PATH"], "/Users/c/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")
        XCTAssertEqual(env["HOME"], "/Users/c")
    }

    func testParsesStreamEvents() {
        let toolLine = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Reading the page."},{"type":"tool_use","name":"mcp__figma-remote__use_figma","input":{}}]}}"#
        XCTAssertEqual(ClaudeStreamEvent.parse(toolLine), [
            .text("Reading the page."),
            .toolUse(name: "mcp__figma-remote__use_figma", label: "Editing the canvas"),
        ])
        let done = #"{"type":"result","subtype":"success","is_error":false,"result":"Built a settings screen.","num_turns":9}"#
        XCTAssertEqual(ClaudeStreamEvent.parse(done), [.result(success: true, text: "Built a settings screen.", turns: 9)])
        let failed = #"{"type":"result","subtype":"error_max_turns","is_error":true}"#
        XCTAssertEqual(ClaudeStreamEvent.parse(failed),
                       [.result(success: false, text: "The build stopped: error_max_turns", turns: nil)])
        XCTAssertEqual(ClaudeStreamEvent.parse(#"{"type":"system","subtype":"init"}"#), [])
        XCTAssertEqual(ClaudeStreamEvent.parse("not json"), [])
    }

    func testToolLabels() {
        XCTAssertEqual(ClaudeStreamEvent.label(forTool: "mcp__figma-remote__get_screenshot"), "Checking the result")
        XCTAssertEqual(ClaudeStreamEvent.label(forTool: "mcp__fluentui__get_component"), "Get Component")
    }
}
