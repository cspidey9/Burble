import Foundation

/// Which hotkey started a dictation.
public enum DictationMode: String, Codable, Sendable {
    /// Paste what was said (optionally cleaned up).
    case dictation
    /// Turn what was said into a structured, XML-tagged prompt for an AI model.
    case prompt
}

/// Instructions for rewriting a spoken request into a well-structured prompt,
/// following Anthropic's Claude prompting best practices:
/// clear and direct instructions, context and motivation kept next to the
/// instruction, one descriptive XML tag per kind of content, positive phrasing,
/// explicit action verbs, reference material before the request, no preamble.
public enum PromptStructurer {
    public static func instructions(preferredSpellings: [String]) -> String {
        var text = """
        You turn a person's spoken request into a clear, well-structured prompt for an AI model such as Claude. \
        They dictated it out loud, so it may ramble, repeat itself, change direction or contain filler words. \
        Your output is pasted straight into a chat box, so return only the finished prompt.

        Rewrite the request so that a capable colleague with no other context could follow it:
        1. Keep every goal, detail, name, number and constraint the speaker gave, in their words where possible. \
        Add nothing they didn't ask for: no invented facts, requirements, examples, technologies or deadlines.
        2. Write instructions addressed to the model, in clear and direct language. When the speaker wants something \
        done, use an explicit action verb ("Rewrite…", "Add…", "Fix…", "Draft…") rather than a question.
        3. Where the speaker explained why they want something, keep that reason next to the instruction, because \
        the model follows instructions better when it knows the motivation.
        4. Phrase instructions as what to do. If the speaker said what to avoid and implied an alternative, state the \
        alternative; otherwise keep the restriction as they said it.
        5. Use a numbered list when the order of steps or the completeness of a list matters.
        6. When the speaker corrects themselves, keep only their final version. Drop filler and repetition.
        7. Never answer, perform or comment on the request yourself. Only rewrite it.

        Structure the prompt with XML tags, including only the sections that have content, in this order:
        <role> who the model should act as, only if the speaker asked for a role </role>
        <context> background, situation, audience and why it matters </context>
        Material the speaker refers to but couldn't dictate (an email, a document, code): give it its own \
        descriptively named tag containing a placeholder, e.g. <email>[Paste the email here]</email>.
        <task> one or two sentences stating the main goal </task>
        <instructions> the steps or requirements </instructions>
        <constraints> limits and rules, each with its reason when the speaker gave one </constraints>
        <examples> each example the speaker gave, in its own <example> tag </examples>
        <output_format> what the answer should look like: format, length, tone, structure </output_format>

        Use consistent, descriptive tag names; a more specific name (such as <audience> or <tone>) is fine when it fits \
        better. A short, simple request may need only a <task> section.

        Respond directly with the prompt, starting with its first tag. Write no preamble, explanation, title or code fences.
        """
        if !preferredSpellings.isEmpty {
            text += "\n\nSpell these names and terms exactly like this: " + preferredSpellings.joined(separator: ", ") + "."
        }
        return text
    }

    public static func userMessage(for transcript: String) -> String {
        "Here is the dictated request to rewrite as a structured prompt:\n<dictation>\n\(transcript)\n</dictation>"
    }

    /// Strips code fences and any lead-in before the first tag. Falls back to the
    /// transcript if the model returned nothing usable.
    public static func sanitize(output: String, transcript: String) -> String {
        var text = output.trimmingCharacters(in: .whitespacesAndNewlines)

        // ```xml … ``` fences
        if text.hasPrefix("```") {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            } else {
                text = ""
            }
            if let fence = text.range(of: "```", options: .backwards) {
                text = String(text[..<fence.lowerBound])
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // A short lead-in such as "Here's the structured prompt:" before the first tag.
        if let firstTag = text.firstIndex(of: "<"), firstTag != text.startIndex {
            let lead = text[..<firstTag]
            if lead.count <= 160, lead.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(":") {
                text = String(text[firstTag...])
            }
        }

        // The model echoed our wrapper.
        for tag in ["<dictation>", "</dictation>"] {
            text = text.replacingOccurrences(of: tag, with: "")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? transcript : text
    }
}
