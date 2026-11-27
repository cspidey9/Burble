import Foundation

/// A Figma file (and optionally a selected node) parsed from a share link.
public struct FigmaLink: Equatable, Sendable {
    public var fileKey: String
    /// Node ID in API form ("12:34"), from the link's `node-id` ("12-34").
    public var nodeID: String?
    public var url: String

    /// Accepts figma.com/design/…, /file/…, /board/…, /proto/…, /make/… and branch links.
    public static func parse(_ text: String) -> FigmaLink? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let host = components.host?.lowercased(),
              host == "figma.com" || host.hasSuffix(".figma.com") else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard let kindIndex = parts.firstIndex(where: { ["design", "file", "board", "proto", "make", "slides"].contains($0) }),
              parts.count > kindIndex + 1 else { return nil }
        var key = parts[kindIndex + 1]
        // figma.com/design/<fileKey>/branch/<branchKey>/… → the branch key is the file to edit.
        if parts.count > kindIndex + 3, parts[kindIndex + 2] == "branch" {
            key = parts[kindIndex + 3]
        }
        guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        let node = components.queryItems?.first(where: { $0.name == "node-id" })?.value
            .map { $0.replacingOccurrences(of: "-", with: ":") }
        return FigmaLink(fileKey: key, nodeID: node?.isEmpty == true ? nil : node, url: trimmed)
    }
}

/// Figma MCP tools that only read, and tools that change files.
public enum FigmaTools {
    public static let readOnly = ["create_session", "get_metadata", "get_screenshot", "get_design_context",
                                  "search_design_system", "get_variable_defs", "get_libraries",
                                  "get_code_connect_map", "whoami"]
    public static let writing = ["use_figma", "generate_figma_design", "create_new_file", "upload_assets",
                                 "send_code_to_figma", "html_to_figma", "add_code_connect_map", "create_branch",
                                 "send_code_connect_mappings", "generate_diagram"]

    /// The Figma MCP server's name, taken from the allowed-tool rules ("mcp__figma-remote" → "figma-remote").
    public static func serverName(in allowedTools: [String]) -> String {
        let figma = allowedTools.first { $0.lowercased().contains("figma") } ?? "mcp__figma-remote"
        let trimmed = figma.hasPrefix("mcp__") ? String(figma.dropFirst(5)) : figma
        return trimmed.components(separatedBy: "__").first ?? trimmed
    }
}

/// Tools a FigmaClaud run never needs; denied outright as a safety net.
let deniedCoreTools = ["Bash", "Edit", "Write", "NotebookEdit", "WebFetch", "WebSearch", "Task"]

/// Step 1, read only: confirm the selection is a frame and draft a plan for approval.
public struct FigmaPreflight: Equatable, Sendable {
    public var prompt: String
    public var link: FigmaLink
    public var model: String
    public var allowedTools: [String]

    public init(prompt: String, link: FigmaLink, model: String = "sonnet",
                allowedTools: [String] = ["mcp__figma-remote"]) {
        self.prompt = prompt
        self.link = link
        self.model = model
        self.allowedTools = allowedTools
    }

    public var systemPrompt: String {
        """
        You are checking a Figma selection before anything is built. Do not change the file in any way.

        File key: \(link.fileKey). Selected node: \(link.nodeID ?? "none").
        1. Read the selected node with the Figma tools.
        2. Report its type exactly as Figma names it (FRAME, TEXT, GROUP, SECTION, COMPONENT, INSTANCE, CANVAS and so on) and its name.
        3. If it is a FRAME, write a plan of two to four sentences describing what you would build inside that \
        frame for the user's request, using the file's existing components and styles where they fit. \
        If it is not a FRAME, leave the plan empty.
        """
    }

    public static func jsonSchema() -> [String: Any] {
        let properties: [String: Any] = [
            "node_type": ["type": "string"],
            "node_name": ["type": "string"],
            "plan": ["type": "string"],
        ]
        return ["type": "object", "additionalProperties": false,
                "required": Array(properties.keys).sorted(), "properties": properties]
    }

    /// Arguments for `claude`: only read-only Figma tools are allowed; editing tools are denied.
    public var arguments: [String] {
        let server = FigmaTools.serverName(in: allowedTools)
        let schema = (try? JSONSerialization.data(withJSONObject: Self.jsonSchema(), options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        var args = ["-p", "Request to plan (do not build it yet):\n\(prompt)",
                    "--output-format", "json",
                    "--json-schema", schema,
                    "--append-system-prompt", systemPrompt,
                    "--max-turns", "8",
                    "--no-session-persistence",
                    "--allowedTools", FigmaTools.readOnly.map { "mcp__\(server)__\($0)" }.joined(separator: ","),
                    "--disallowedTools", (deniedCoreTools + FigmaTools.writing.map { "mcp__\(server)__\($0)" })
                        .joined(separator: ",")]
        if !model.isEmpty { args += ["--model", model] }
        return args
    }
}

public struct FigmaPreflightResult: Equatable, Sendable {
    public var nodeType: String
    public var nodeName: String
    public var plan: String

    public init(nodeType: String, nodeName: String, plan: String) {
        self.nodeType = nodeType
        self.nodeName = nodeName
        self.plan = plan
    }

    public var isFrame: Bool { nodeType.trimmingCharacters(in: .whitespaces).uppercased() == "FRAME" }

    public enum ParseError: Error, LocalizedError, Equatable {
        case notJSON
        case failed(String)
        case missingResult

        public var errorDescription: String? {
            switch self {
            case .notJSON: return "Claude Code returned something unexpected."
            case let .failed(message): return message
            case .missingResult: return "Claude Code didn't report what is selected."
            }
        }
    }

    /// Parses `claude -p --output-format json --json-schema …` output.
    public static func parse(_ data: Data) throws -> FigmaPreflightResult {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ParseError.notJSON
        }
        if json["is_error"] as? Bool == true {
            throw ParseError.failed(json["result"] as? String ?? "The selection check failed (\(json["subtype"] as? String ?? "error")).")
        }
        guard let output = json["structured_output"] as? [String: Any],
              let type = output["node_type"] as? String else { throw ParseError.missingResult }
        return FigmaPreflightResult(nodeType: type,
                                    nodeName: output["node_name"] as? String ?? "",
                                    plan: output["plan"] as? String ?? "")
    }
}

/// Step 2, after the user approves: build inside the selected frame.
public struct FigmaBuildPlan: Equatable, Sendable {
    public var prompt: String
    public var link: FigmaLink
    public var frameName: String
    /// The plan the user approved.
    public var approvedPlan: String
    /// Claude Code model alias or name, or "" for the user's Claude Code default.
    public var model: String
    /// Claude Code permission rules for the tools the build may use, e.g. "mcp__figma-remote".
    public var allowedTools: [String]
    public var maxTurns: Int

    public init(prompt: String, link: FigmaLink, frameName: String = "", approvedPlan: String = "",
                model: String = "sonnet", allowedTools: [String] = ["mcp__figma-remote"], maxTurns: Int = 60) {
        self.prompt = prompt
        self.link = link
        self.frameName = frameName
        self.approvedPlan = approvedPlan
        self.model = model
        self.allowedTools = allowedTools
        self.maxTurns = maxTurns
    }

    public static var deniedTools: [String] { deniedCoreTools }

    /// Instructions appended to Claude Code's system prompt for the build.
    public var systemPrompt: String {
        let frame = frameName.isEmpty ? "the selected frame" : "the frame “\(frameName)”"
        var text = """
        You are FigmaClaud, building a design in the user's Figma file with the Figma MCP tools. \
        The user dictated the request, checked the plan below and approved building it, and is watching the canvas.

        Where to build: file key \(link.fileKey), inside \(frame) (node \(link.nodeID ?? "unknown")). \
        Put everything you create inside this frame, because the user chose it as the place for the design. \
        Leave every layer outside this frame exactly as it is, and create nothing at the top level of the page. \
        If that node is missing or is not a frame, stop without changing anything and say so.

        How to build:
        1. Read the frame and the file's design system (components, text styles, color and spacing variables) \
        so the result matches what is already there.
        2. Build the approved plan inside the frame, using auto layout, existing components and variables where they fit, \
        and clear layer names.
        3. When done, take a screenshot of the frame, fix obvious problems, then reply with one or two sentences \
        describing what you built.
        """
        if !approvedPlan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text += "\n\nApproved plan:\n\(approvedPlan)"
        }
        return text
    }

    /// Arguments for `claude`, without the executable.
    public var arguments: [String] {
        var args = ["-p", prompt,
                    "--output-format", "stream-json", "--verbose",
                    "--append-system-prompt", systemPrompt,
                    "--max-turns", String(maxTurns),
                    "--no-session-persistence"]
        if !model.isEmpty { args += ["--model", model] }
        let allowed = allowedTools.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !allowed.isEmpty { args += ["--allowedTools", allowed.joined(separator: ",")] }
        args += ["--disallowedTools", Self.deniedTools.joined(separator: ",")]
        return args
    }

    /// The environment for `claude`: API keys removed so usage goes to the user's
    /// Claude subscription (Max plan) instead of API billing; common tool folders
    /// added to PATH because apps launched from Finder get a minimal one.
    public static func environment(from base: [String: String], home: String) -> [String: String] {
        var env = base
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX"] {
            env.removeValue(forKey: key)
        }
        let extra = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        let existing = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        env["PATH"] = (extra.filter { !existing.contains($0) } + existing).joined(separator: ":")
        return env
    }
}

/// One line of `claude -p --output-format stream-json`, reduced to what Burble shows.
public enum ClaudeStreamEvent: Equatable, Sendable {
    /// Claude called a tool; `label` is a friendly description.
    case toolUse(name: String, label: String)
    case text(String)
    case result(success: Bool, text: String, turns: Int?)

    public static func parse(_ line: String) -> [ClaudeStreamEvent] {
        guard let data = line.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = json["type"] as? String else { return [] }
        switch type {
        case "assistant":
            let content = (json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            return content.compactMap { block in
                switch block["type"] as? String {
                case "tool_use":
                    let name = block["name"] as? String ?? "tool"
                    return .toolUse(name: name, label: label(forTool: name))
                case "text":
                    let text = (block["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : .text(text)
                default:
                    return nil
                }
            }
        case "result":
            let isError = json["is_error"] as? Bool ?? false
            let subtype = json["subtype"] as? String ?? ""
            let text = json["result"] as? String ?? (isError ? "The build stopped: \(subtype)" : "")
            return [.result(success: !isError && subtype == "success", text: text, turns: json["num_turns"] as? Int)]
        default:
            return []
        }
    }

    /// "mcp__figma-remote__use_figma" → "Editing the canvas".
    public static func label(forTool name: String) -> String {
        let short = name.components(separatedBy: "__").last ?? name
        switch short {
        case "use_figma": return "Editing the canvas"
        case "get_screenshot": return "Checking the result"
        case "get_metadata", "get_design_context", "get_figjam": return "Reading the file"
        case "search_design_system", "get_libraries", "get_variable_defs": return "Looking at the design system"
        case "create_session": return "Connecting to Figma"
        case "generate_figma_design": return "Generating the design"
        case "create_new_file": return "Creating a file"
        case "upload_assets": return "Uploading images"
        default: return short.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
