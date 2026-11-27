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

/// Settings for one FigmaClaud run.
public struct FigmaBuildPlan: Equatable, Sendable {
    public var prompt: String
    public var link: FigmaLink
    /// Claude Code model alias or name, or "" for the user's Claude Code default.
    public var model: String
    /// Claude Code permission rules for the tools the build may use, e.g. "mcp__figma-remote".
    public var allowedTools: [String]
    public var maxTurns: Int

    public init(prompt: String, link: FigmaLink, model: String = "sonnet",
                allowedTools: [String] = ["mcp__figma-remote"], maxTurns: Int = 60) {
        self.prompt = prompt
        self.link = link
        self.model = model
        self.allowedTools = allowedTools
        self.maxTurns = maxTurns
    }

    /// Tools a design build never needs; denied outright as a safety net.
    public static let deniedTools = ["Bash", "Edit", "Write", "NotebookEdit", "WebFetch", "WebSearch", "Task"]

    /// Instructions appended to Claude Code's system prompt for the build.
    public var systemPrompt: String {
        let target: String
        if let node = link.nodeID {
            target = "Figma file key \(link.fileKey). The user has node \(node) selected; place the new frame to the right of it."
        } else {
            target = "Figma file key \(link.fileKey). Nothing is selected; place the new frame to the right of the existing content on the current page."
        }
        return """
        You are FigmaClaud, building designs directly in the user's Figma file with the Figma MCP tools. \
        The user dictated the request by voice and is watching the canvas, so work only in Figma and keep text replies short.

        Target: \(target)

        How to build:
        1. Read before you write: look at the page structure, the selected node and the file's design system \
        (components, text styles, color and spacing variables) so the result matches what is already there.
        2. Create one new top-level frame named "FigmaClaud – " followed by a short title for the request, \
        with a 100 px gap from its neighbor. Build everything inside that frame. When the request clearly asks to \
        change the selected node itself, edit it in place instead.
        3. Use auto layout, existing components and variables wherever they fit, and give layers clear names.
        4. Leave every layer outside your frame unchanged, because the file belongs to the user.
        5. When done, take a screenshot of your frame, fix obvious problems, then reply with one or two sentences \
        describing what you built.
        """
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
