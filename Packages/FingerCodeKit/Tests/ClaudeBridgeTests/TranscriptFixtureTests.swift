import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct EarlyTranscriptTests {
    let conversation: Conversation

    init() throws {
        conversation = try Fixture.early.conversation()
    }

    @Test func readsTheEnvelopeAndLeavesTheTitleToTheSummary() {
        #expect(conversation.sessionID == "session-2-1-119")
        #expect(conversation.title == nil)
        #expect(conversation.projectDirectory == "/work/demo")
        #expect(conversation.gitBranch == "main")
        #expect(conversation.cliVersion == "2.1.119")
        #expect(conversation.unrecognisedEntryCount == 0)
    }

    @Test func aRewoundBranchIsLeftOut() {
        #expect(conversation.turns.map(\.id) == ["a-u1", "a-u2", "a-u3"])
        #expect(!conversation.turns.flatMap(\.texts).contains("Cambiado a hola."))
    }

    @Test func oneResponseSplitOverSeveralLinesKeepsItsOrder() throws {
        let turn = try #require(conversation.turns.first)
        #expect(turn.prompt.kind == .typed)
        #expect(turn.prompt.text == "Add a greeting function\nwith tests, and keep it small")
        #expect(turn.prompt.headline == "Add a greeting function")
        let startedAt = try #require(turn.startedAt)
        #expect(abs(startedAt.timeIntervalSince1970 - 1_772_359_201.1) < 0.001)
        #expect(turn.model == "claude-opus-4-1")
        #expect(turn.durationMilliseconds == nil)
        #expect(!turn.wasInterrupted)
        #expect(turn.items.map(\.id) == ["a-a1", "a-a2", "toolu_a_read", "toolu_a_edit", "a-a5"])
        #expect(turn.items[0] == .thinking(id: "a-a1", text: "The user wants a greeting function."))
        #expect(turn.items[1] == .text(id: "a-a2", markdown: "I will read the file **first**."))
    }

    @Test func readShowsItsPathAndResult() throws {
        let read = try #require(conversation.turns.first?.tools.first)
        #expect(read.name == "Read")
        #expect(read.target == "/work/demo/greet.py")
        #expect(read.input == "{\n  \"file_path\" : \"/work/demo/greet.py\"\n}")
        #expect(read.result == ToolResult(text: "     1\tdef greet():\n     2\t    pass\n"))
        #expect(read.fileEdit == nil)
    }

    @Test func editCarriesTheStructuredPatch() throws {
        let turn = try #require(conversation.turns.first)
        let edit = try #require(turn.tools.last?.fileEdit)
        #expect(edit.path == "/work/demo/greet.py")
        #expect(!edit.isNewFile)
        #expect(edit.addedLines == 2)
        #expect(edit.removedLines == 1)
        let lines = [" def greet():", "-    pass", "+    # say hello", "+    return \"hello\""]
        #expect(edit.hunks == [FileEdit.Hunk(oldStart: 1, newStart: 1, lines: lines)])
        #expect(turn.editedFiles == ["/work/demo/greet.py"])
    }

    @Test func writeOfANewFileCountsItsLines() throws {
        let write = try #require(conversation.turns[1].tools.first)
        #expect(write.name == "Write")
        #expect(write.target == "/work/demo/README.md")
        #expect(write.fileEdit == FileEdit(path: "/work/demo/README.md", isNewFile: true, addedLines: 3))
        #expect(write.result?.outcome == .success)
    }

    @Test func imagesInAPromptAreCounted() {
        let prompt = conversation.turns[2].prompt
        #expect(prompt.text == "What is in this screenshot?")
        #expect(prompt.imageCount == 1)
    }
}

@Suite struct CompactedTranscriptTests {
    let conversation: Conversation

    init() throws {
        conversation = try Fixture.compacted.conversation()
    }

    @Test func customTitleWinsOverALaterGeneratedOne() {
        #expect(conversation.title == "Parser refactor")
    }

    @Test func turnsBeforeTheCompactionAreStillShown() {
        #expect(conversation.turns.map(\.id) == ["b-u1", "b-c1", "b-cs", "b-u2", "b-s1", "b-u3"])
        #expect(
            conversation.turns.map(\.prompt.kind) == [
                .typed, .command(name: "/compact", arguments: "keep the plan"), .compactionSummary, .typed, .shell,
                .typed,
            ])
        #expect(conversation.turns[1].prompt.text == "/compact keep the plan")
        #expect(conversation.turns[1].markers == [.compaction(trigger: "manual", tokensBefore: 152_000)])
        #expect(conversation.turns[2].prompt.text.hasPrefix("This session is being continued."))
        #expect(conversation.turns[2].markers == [.commandOutput(text: "Compacted (ctrl+o to see full summary)")])
    }

    @Test func parallelToolCallsGetTheirResultsByID() {
        let tools = conversation.turns[0].tools
        #expect(tools.map(\.name) == ["Grep", "Glob", "Agent", "Bash"])
        #expect(tools[0].target == #"parse\("#)
        #expect(tools[0].result?.text == "Sources/A.swift:3\nSources/B.swift:9")
        #expect(tools[1].target == "**/*.swift")
        #expect(tools[1].result?.text == "Sources/A.swift\nSources/B.swift")
    }

    @Test func anAgentCallLinksToItsSubagent() {
        let agent = conversation.turns[0].tools[2]
        #expect(agent.target == "Survey call sites")
        #expect(agent.subagentID == "a1b2c3d4")
        #expect(agent.result == ToolResult(text: "Two callers found."))
    }

    @Test func aDeniedToolAndTheInterruptionThatFollows() {
        let turn = conversation.turns[0]
        let denied = turn.tools[3]
        #expect(denied.target == "rm -rf build")
        #expect(denied.result?.outcome == .denied)
        #expect(turn.markers == [.interrupted])
        #expect(turn.wasInterrupted)
        #expect(turn.items.last?.id == "b-i1")
    }

    @Test func aChangeOfModelIsMarkedOnce() {
        let turn = conversation.turns[3]
        #expect(turn.markers == [.modelChanged(to: "claude-sonnet-4-5")])
        #expect(turn.texts == ["Switching to the tests."])
        #expect(turn.model == "claude-sonnet-4-5")
        #expect(conversation.turns[5].markers == [.interrupted])
    }

    @Test func shellInputAndItsOutput() {
        let turn = conversation.turns[4]
        #expect(turn.prompt == Prompt(kind: .shell, text: "swift test"))
        #expect(turn.markers == [.commandOutput(text: "Executed 12 tests")])
    }

    @Test func anInterruptedCommand() throws {
        let turn = conversation.turns[5]
        let bash = try #require(turn.tools.first)
        #expect(bash.target == "make bench…")
        #expect(bash.result?.outcome == .interrupted)
        #expect(turn.wasInterrupted)
    }

    @Test func anUnknownSystemSubtypeIsCounted() {
        #expect(conversation.unrecognisedEntryCount == 1)
    }
}

@Suite struct RecentTranscriptTests {
    let conversation: Conversation

    init() throws {
        conversation = try Fixture.recent.conversation()
    }

    @Test func unknownShapesAreCountedAndPlumbingIsNot() {
        // An unknown content block, attachment kind, system subtype and entry type, and one malformed line.
        // The request records, `cost-state` and the last line, cut short, are not counted.
        #expect(conversation.unrecognisedEntryCount == 5)
        #expect(conversation.title == "Fix the flaky clock test")
        #expect(conversation.cliVersion == "2.1.339")
    }

    @Test func turnsStartAtPromptsOfEveryKind() {
        #expect(conversation.turns.map(\.id) == ["c-u1", "c-l1", "c-u2", "c-n1", "c-u3", "c-q1"])
        #expect(
            conversation.turns.map(\.prompt.kind) == [
                .typed, .command(name: "/model", arguments: "sonnet"), .typed,
                .automatic(source: "task-notification"), .typed, .typed,
            ])
        #expect(conversation.turns[3].prompt.text == "Background build finished")
        #expect(conversation.turns[5].prompt.text == "Also update the changelog")
    }

    @Test func aParallelCallOffTheChainStillBelongsToItsResponse() {
        let turn = conversation.turns[0]
        #expect(turn.items.map(\.id) == ["c-a1", "toolu_c_read", "toolu_c_bash", "c-a4"])
        #expect(turn.tools[0].result?.text == "     1\timport Testing\n[image]\n[document]")
        #expect(turn.tools[1].target == "swift test --filter Flaky")
        #expect(turn.tools[1].result == ToolResult(text: "1 test failed"))
        #expect(turn.durationMilliseconds == 4200)
        #expect(turn.model == "claude-opus-4-1")
    }

    @Test func localCommandOutputRecordedAsASystemEntry() {
        #expect(conversation.turns[1].prompt.text == "/model sonnet")
        #expect(conversation.turns[1].markers == [.commandOutput(text: "Set model to sonnet")])
    }

    @Test func anAPIErrorIsAMarkerNotAnAnswer() {
        let turn = conversation.turns[2]
        #expect(turn.markers == [.apiError(message: "API Error: 529 Overloaded. Try again in a moment.")])
        #expect(turn.texts.isEmpty)
        #expect(turn.model == nil)
    }

    @Test func anAutomaticTurnWithItsDurationAndNotice() {
        let turn = conversation.turns[3]
        #expect(
            turn.markers == [
                .modelChanged(to: "claude-sonnet-4-5"), .notice(text: "While you were away: the build finished."),
            ])
        #expect(turn.texts == ["The background build is done."])
        #expect(turn.durationMilliseconds == 900)
    }

    @Test func longResultsAreCut() throws {
        let result = try #require(conversation.turns[4].tools.first?.result)
        #expect(result.isTruncated)
        #expect(result.text.count == TranscriptParser.resultTextLimit)
    }

    @Test func aCallWithoutAResultAndAnUnknownToolsTarget() throws {
        let turn = conversation.turns[5]
        let call = try #require(turn.tools.first)
        #expect(call.name == "mcp__tracker__create_issue")
        #expect(call.target == "Update the changelog")
        #expect(call.result == nil)
        #expect(call.input.contains("\"labels\" : [\n      \"a\",\n      \"b\"\n    ]"))
        #expect(turn.texts == ["Changelog updated and pushed."])
        #expect(turn.markers == [.notice(text: "Update available")])
    }
}
