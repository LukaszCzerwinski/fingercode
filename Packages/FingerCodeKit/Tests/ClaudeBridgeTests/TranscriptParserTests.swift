import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct TranscriptParserTests {
    @Test func inputThatIsNotATranscriptIsCountedNotThrown() {
        #expect(TranscriptParser.conversation(from: Data(), sessionID: "s") == Conversation(sessionID: "s"))
        let noise = Data([0xFF, 0x00, 0x0A, 0x7B, 0x22, 0x0A, 0x0A, 0xC3])
        #expect(TranscriptParser.conversation(from: noise, sessionID: "s").turns.isEmpty)
        let values = Data("[]\n42\nnull\n{}\n{\"type\":7}\n{\"type\":\"user\"}\n".utf8)
        let conversation = TranscriptParser.conversation(from: values, sessionID: "s")
        #expect(conversation.turns.isEmpty)
        #expect(conversation.unrecognisedEntryCount == 6)
    }

    @Test func aCompleteLastLineWithoutANewlineIsRead() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "Hello")
        let data = Data(builder.lines.joined(separator: "\n").utf8)
        #expect(TranscriptParser.conversation(from: data, sessionID: "s").turns.map(\.id) == ["u1"])
    }

    @Test func theRecordedLeafDecidesWhenLaterEntriesAreOnAnotherBranch() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "First")
        builder.assistant("a1", parent: "u1", message: "m1", block: TranscriptBuilder.text("One"))
        builder.user("u2", parent: "a1", "Kept")
        builder.assistant("a2", parent: "u2", message: "m2", block: TranscriptBuilder.text("Two"))
        builder.user("u3", parent: "a1", "Abandoned")
        builder.assistant("a3", parent: "u3", message: "m3", block: TranscriptBuilder.text("Three"))
        builder.add(["type": "last-prompt", "leafUuid": "u2", "lastPrompt": "Kept"])
        let conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.turns.map(\.id) == ["u1", "u2"])
        #expect(conversation.turns[1].texts == ["Two"])
    }

    @Test func aLeafThatDoesNotResolveFallsBackToTheLastEntry() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "First")
        builder.assistant("a1", parent: "u1", message: "m1", block: TranscriptBuilder.text("One"))
        builder.add(["type": "last-prompt", "leafUuid": "gone"])
        #expect(TranscriptParser.conversation(from: builder.data, sessionID: "s").turns.first?.texts == ["One"])
    }

    @Test func aBoundaryWhoseLogicalParentIsMissingContinuesWithWhatCameBefore() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "Before")
        builder.assistant("a1", parent: "u1", message: "m1", block: TranscriptBuilder.text("One"))
        builder.system("cb", parent: nil, subtype: "compact_boundary", extra: ["logicalParentUuid": "gone"])
        builder.user("cs", parent: "cb", "Summary", extra: ["isCompactSummary": true])
        builder.user("u2", parent: "cs", "After")
        let conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.turns.map(\.id) == ["u1", "cs", "u2"])
        #expect(conversation.turns[0].markers == [.compaction(trigger: nil, tokensBefore: nil)])
    }

    @Test func messagesReappendedAfterCompactionAreShownOnce() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "Before")
        builder.assistant("a1", parent: "u1", message: "m1", block: TranscriptBuilder.text("Kept verbatim"))
        builder.system("cb", parent: nil, subtype: "compact_boundary", extra: ["logicalParentUuid": "a1"])
        builder.user("cs", parent: "cb", "Summary", extra: ["isCompactSummary": true])
        builder.assistant("a1", parent: "cs", message: "m1", block: TranscriptBuilder.text("Kept verbatim"))
        builder.user("u2", parent: "a1", "After")
        let conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.turns.map(\.id) == ["u1", "cs", "u2"])
        #expect(conversation.turns.flatMap(\.texts) == ["Kept verbatim"])
    }

    @Test func metaEntriesAndToolResultsDoNotStartTurns() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "Go")
        builder.user("m1", parent: "u1", "<system-reminder>context</system-reminder>", extra: ["isMeta": true])
        let call: [String: Any] = ["type": "tool_use", "id": "t1", "name": "Bash", "input": ["command": "ls"]]
        builder.assistant("a1", parent: "m1", message: "m1", block: call)
        let result: [String: Any] = ["type": "tool_result", "tool_use_id": "t1", "content": "boom", "is_error": true]
        builder.user("r1", parent: "a1", [result])
        let conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.turns.count == 1)
        #expect(conversation.turns[0].tools.first?.result == ToolResult(outcome: .error, text: "boom"))
    }

    @Test func scheduledAndContinuationPromptsAreAutomatic() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "Check the build", extra: ["turnOrigin": "scheduled"])
        builder.user("u2", parent: "u1", "Continue", extra: ["origin": ["kind": "auto-continuation"]])
        builder.user("u3", parent: "u2", "Typed", extra: ["origin": ["kind": "human"], "turnOrigin": "human"])
        let kinds = TranscriptParser.conversation(from: builder.data, sessionID: "s").turns.map(\.prompt.kind)
        #expect(kinds == [.automatic(source: "scheduled"), .automatic(source: "auto-continuation"), .typed])
    }

    @Test func theLinesAroundPastedTextAreNotPartOfThePrompt() {
        // Recorded with 2.1.346: a prompt that is one paste, and a paste between typed lines.
        var builder = TranscriptBuilder()
        let open = "<pasted_content id=\"9b4d\">"
        let close = "</pasted_content id=\"9b4d\">"
        builder.user("u1", parent: nil, "\n\n\(open)\nFix the page.\nUse <b> tags.\n\(close)\n")
        builder.user(
            "u2", parent: "u1", "Assign these:\n\n\n\(open)\nA, a@example.com\n\(close)\n\n\nThen send.")
        builder.user("u3", parent: "u2", "Keep <pasted_content> in a sentence, and\n</pasted_content>x as it is.")
        let turns = TranscriptParser.conversation(from: builder.data, sessionID: "s").turns
        #expect(
            turns.map(\.prompt.text) == [
                "Fix the page.\nUse <b> tags.",
                "Assign these:\n\nA, a@example.com\n\nThen send.",
                "Keep <pasted_content> in a sentence, and\n</pasted_content>x as it is.",
            ])
        #expect(turns.first?.prompt.headline == "Fix the page.")
    }

    @Test func outputBeforeAnyPromptIsKept() {
        var builder = TranscriptBuilder()
        builder.assistant("a1", parent: nil, message: "m1", block: TranscriptBuilder.text("Carried over"))
        let conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.turns.map(\.prompt.kind) == [.automatic(source: "session-start")])
        #expect(conversation.turns.first?.texts == ["Carried over"])
    }

    @Test func toolTargetsAreOneShortLine() {
        #expect(
            AssistantEntryDecoder.target(tool: "WebFetch", input: ["url": "https://example.com", "prompt": "x"])
                == "https://example.com")
        #expect(AssistantEntryDecoder.target(tool: "WebSearch", input: ["query": "swift testing"]) == "swift testing")
        #expect(AssistantEntryDecoder.target(tool: "NotebookEdit", input: ["notebook_path": "/a.ipynb"]) == "/a.ipynb")
        #expect(AssistantEntryDecoder.target(tool: "Task", input: ["description": "Look", "prompt": "long"]) == "Look")
        #expect(
            AssistantEntryDecoder.target(tool: "Other", input: ["count": 3, "zeta": "last", "alpha": "first"])
                == "first")
        #expect(AssistantEntryDecoder.target(tool: "Other", input: ["count": 3]).isEmpty)
        let long = String(repeating: "a", count: 300)
        #expect(AssistantEntryDecoder.target(tool: "Bash", input: ["command": long]).count == 201)
    }

    /// 10,000 conversation entries in about 20 MB, a quarter of it request plumbing. The bound is generous
    /// because tests run unoptimised; the target for an optimised build is 500 ms.
    @Test func aLargeTranscriptIsParsedQuickly() {
        let data = LargeTranscript.make(turns: 500, callsPerTurn: 9)
        let clock = ContinuousClock()
        var conversation = Conversation(sessionID: "")
        let elapsed = clock.measure { conversation = TranscriptParser.conversation(from: data, sessionID: "large") }
        let megabytes = (Double(data.count) / 1_048_576).formatted(.number.precision(.fractionLength(1)))
        print("TranscriptParser: \(megabytes) MB, 10,000 entries in \(elapsed)")
        #expect(data.count > 20_000_000)
        #expect(conversation.turns.count == 500)
        #expect(conversation.turns.allSatisfy { $0.tools.count == 9 && $0.tools.allSatisfy { $0.result != nil } })
        #expect(conversation.unrecognisedEntryCount == 0)
        #expect(elapsed < .seconds(5))
    }
}

/// Generates a transcript of the size the Navigator must open without a pause.
enum LargeTranscript {
    /// Each turn is a prompt, `callsPerTurn` tool calls with their results, and a closing text.
    static func make(turns: Int, callsPerTurn: Int) -> Data {
        var builder = TranscriptBuilder()
        let output = String(repeating: "let value = compute(input)  // line of tool output\n", count: 30)
        let request = String(repeating: "request body ", count: 85)
        var parent: String?
        for turn in 0..<turns {
            builder.user("u\(turn)", parent: parent, "Prompt number \(turn)")
            parent = "u\(turn)"
            for call in 0..<callsPerTurn {
                let id = "\(turn)-\(call)"
                let input: [String: Any] = ["command": "swift build --target T\(call)", "description": "Build"]
                let block: [String: Any] = ["type": "tool_use", "id": "toolu_\(id)", "name": "Bash", "input": input]
                builder.assistant("a\(id)", parent: parent, message: "msg_\(id)", block: block)
                let result: [String: Any] = ["type": "tool_result", "tool_use_id": "toolu_\(id)", "content": output]
                let structured: [String: Any] = ["stdout": output, "stderr": "", "interrupted": false]
                builder.user("r\(id)", parent: "a\(id)", [result], extra: ["toolUseResult": structured])
                builder.addRaw(#"{"type":"api-request-blob","hash":"h\#(id)","message":{"content":"\#(request)"}}"#)
                parent = "r\(id)"
            }
            builder.assistant(
                "t\(turn)", parent: parent, message: "msg_t\(turn)", block: TranscriptBuilder.text("Done"))
            parent = "t\(turn)"
        }
        return builder.data
    }
}
