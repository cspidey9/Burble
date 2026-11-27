import XCTest
@testable import BurbleCore

final class PromptStructurerTests: XCTestCase {
    let hudDictation = """
    I want to build a new feature for Burble that lets me interact with the heads-up display. \
    The heads-up display should print a word-by-word summary of what I'm dictating in real-time beside the \
    speech input asset. I should see one to four words at a time with either side of the words fading out to \
    fully transparent.
    """

    // MARK: Rendering

    func testRendersSectionsInOrderAndSkipsEmptyOnes() {
        let prompt = StructuredPrompt(
            context: "Burble is a macOS dictation app.",
            task: "Build a live word-by-word transcript in the HUD.",
            instructions: ["Show one to four words at a time.", "Fade both edges to transparent."],
            constraints: ["Keep it lightweight."]
        )
        XCTAssertEqual(prompt.renderXML(), """
        <context>
        Burble is a macOS dictation app.
        </context>

        <task>
        Build a live word-by-word transcript in the HUD.
        </task>

        <instructions>
        1. Show one to four words at a time.
        2. Fade both edges to transparent.
        </instructions>

        <constraints>
        - Keep it lightweight.
        </constraints>
        """)
    }

    func testSingleInstructionIsNotNumberedAndExamplesAndMaterialsRender() {
        let prompt = StructuredPrompt(
            materials: [.init(name: "Customer Email", description: "the customer's email")],
            task: "Reply to this email.",
            instructions: ["Apologize for the delay."],
            examples: ["Hi Sam, sorry for the wait…"],
            outputFormat: "Under 120 words."
        )
        let xml = prompt.renderXML()
        XCTAssertTrue(xml.contains("<customer_email>\n[Paste the customer's email here]\n</customer_email>"))
        XCTAssertTrue(xml.contains("<instructions>\nApologize for the delay.\n</instructions>"))
        XCTAssertTrue(xml.contains("<examples>\n<example>\nHi Sam, sorry for the wait…\n</example>\n</examples>"))
        XCTAssertTrue(xml.hasSuffix("<output_format>\nUnder 120 words.\n</output_format>"))
        XCTAssertTrue(xml.range(of: "<customer_email>")!.lowerBound < xml.range(of: "<task>")!.lowerBound)
    }

    func testTagNames() {
        XCTAssertEqual(StructuredPrompt.tagName("Customer Email!"), "customer_email")
        XCTAssertEqual(StructuredPrompt.tagName("  "), "material")
        XCTAssertEqual(StructuredPrompt.tagName("2024 report"), "material_2024_report")
    }

    // MARK: Checks

    func testRejectsEmptyTaskAndLeakedInstructions() {
        XCTAssertEqual(StructuredPrompt(task: "  ").problem(), .emptyTask)
        // What the on-device model actually produced: Burble's own instructions.
        let leaked = StructuredPrompt(
            role: "Spaidal",
            task: "Rewrite the request so that a capable colleague with no other context could follow it.",
            instructions: ["Keep every goal, detail, name, number and constraint the speaker gave."]
        )
        XCTAssertEqual(leaked.problem(), .leakedInstructions)
        XCTAssertNil(StructuredPrompt(task: "Build the feature.").problem())
    }

    func testGroundingDropsInventedRoleAndMaterials() {
        let invented = StructuredPrompt(
            role: "Spaidal",
            materials: [.init(name: "email", description: "the email")],
            task: "Build a live transcript in the HUD."
        )
        let grounded = invented.groundedIn(transcript: hudDictation)
        XCTAssertEqual(grounded.role, "")
        XCTAssertEqual(grounded.materials, [])
        XCTAssertEqual(grounded.task, invented.task)
    }

    func testGroundingKeepsWhatWasSaid() {
        let prompt = StructuredPrompt(
            role: "A senior macOS engineer",
            materials: [.init(name: "code", description: "the HUD view code")],
            task: "Review the code."
        )
        let grounded = prompt.groundedIn(transcript: "act as a senior macOS engineer and review the code I'll paste")
        XCTAssertEqual(grounded.role, "A senior macOS engineer")
        XCTAssertEqual(grounded.materials.count, 1)
    }

    // MARK: Model I/O

    func testInstructionsAndUserMessage() {
        let text = PromptStructurer.instructions(preferredSpellings: ["Spaidal"])
        XCTAssertTrue(text.contains("not part of the request): Spaidal."))
        XCTAssertFalse(text.contains("<context>"), "no template for small models to copy")
        XCTAssertEqual(PromptStructurer.userMessage(for: "hi"), "<dictation>\nhi\n</dictation>")
    }

    func testSchemaRequiresEveryProperty() throws {
        let schema = PromptStructurer.jsonSchema()
        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        let required = try XCTUnwrap(schema["required"] as? [String])
        XCTAssertEqual(Set(required), Set(properties.keys))
        XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: schema))
    }

    func testDecodesClaudeJSON() throws {
        let json = """
        {"role":"","context":"Burble is a dictation app.","materials":[],"task":"Build it.",
         "instructions":["Show 1-4 words."],"constraints":[],"examples":[],"output_format":""}
        """
        let prompt = try PromptStructurer.decode(json)
        XCTAssertEqual(prompt.task, "Build it.")
        XCTAssertEqual(prompt.instructions, ["Show 1-4 words."])
    }
}

final class PromptVariantsTests: XCTestCase {
    let vague = "build a cool new feature for burble tomorrow, make it blue and awesome for the user"

    func testOffersEnhancedWhenItHelps() throws {
        let variants = PromptVariants(
            faithful: StructuredPrompt(task: "Build a cool new feature for Burble.", constraints: ["Done by tomorrow.", "Blue theme."]),
            enhanced: StructuredPrompt(role: "A product designer", task: "Build a cool new feature for Burble.",
                                       instructions: ["Propose one concept.", "Outline a one-day build plan."],
                                       outputFormat: "A short proposal."),
            enhancementHelps: true,
            enhancementSummary: "Adds a plan and output format")
        let offer = try XCTUnwrap(variants.offer(for: vague))
        XCTAssertFalse(offer.faithfulXML.contains("<instructions>"))
        let enhanced = try XCTUnwrap(offer.enhancedXML)
        XCTAssertTrue(enhanced.contains("<role>"), "Enhanced may add a role")
        XCTAssertTrue(enhanced.contains("<output_format>"))
        XCTAssertEqual(offer.summary, "Adds a plan and output format")
    }

    func testNoOfferWhenModelSaysItDoesNotHelpOrVersionsMatch() throws {
        let same = StructuredPrompt(task: "Build it.")
        XCTAssertNil(PromptVariants(faithful: same, enhanced: StructuredPrompt(task: "Build it better.", instructions: ["x"]),
                                    enhancementHelps: false, enhancementSummary: "").offer(for: vague)?.enhancedXML)
        XCTAssertNil(PromptVariants(faithful: same, enhanced: same,
                                    enhancementHelps: true, enhancementSummary: "").offer(for: vague)?.enhancedXML)
    }

    func testBadEnhancedFallsBackToFaithfulOnly() throws {
        let variants = PromptVariants(
            faithful: StructuredPrompt(task: "Build it."),
            enhanced: StructuredPrompt(task: "Rewrite the request so that a capable colleague could follow it."),
            enhancementHelps: true, enhancementSummary: "x")
        let offer = try XCTUnwrap(variants.offer(for: vague))
        XCTAssertNil(offer.enhancedXML)
    }

    func testUnusableFaithfulReturnsNil() {
        XCTAssertNil(PromptVariants(faithful: StructuredPrompt(task: ""), enhanced: StructuredPrompt(task: "x"),
                                    enhancementHelps: true, enhancementSummary: "").offer(for: vague))
    }

    func testVariantsSchemaAndDecode() throws {
        let schema = PromptStructurer.variantsJSONSchema()
        XCTAssertEqual(Set(try XCTUnwrap(schema["required"] as? [String])),
                       ["faithful", "enhanced", "enhancement_helps", "enhancement_summary"])
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: schema))
        let p = #"{"role":"","context":"","materials":[],"task":"Build it.","instructions":[],"constraints":[],"examples":[],"output_format":""}"#
        let json = #"{"faithful":\#(p),"enhanced":\#(p),"enhancement_helps":false,"enhancement_summary":""}"#
        let variants = try PromptStructurer.decodeVariants(json)
        XCTAssertFalse(variants.enhancementHelps)
        XCTAssertEqual(variants.faithful.task, "Build it.")
        XCTAssertTrue(PromptStructurer.variantsInstructions(preferredSpellings: []).contains("enhancement_helps"))
    }
}
