import Testing

@testable import ClaudeBridge

@Suite struct ConversationMarkdownTests {
    private let turn = Turn(
        id: "t1", prompt: Prompt(text: "Rename it\n\nand test"),
        items: [
            .thinking(id: "th", text: "secret"),
            .text(id: "a", markdown: "Looking.\n"),
            .tool(ToolCall(id: "r", name: "Read", target: "src/a.ts")),
            .tool(
                ToolCall(
                    id: "e", name: "Edit", target: "src/a.ts", result: ToolResult(outcome: .error, text: "no"),
                    fileEdit: FileEdit(path: "src/a.ts", addedLines: 2, removedLines: 1))),
            .marker(Marker(id: "m", kind: .modelChanged(to: "opus"))),
            .text(id: "b", markdown: "Done."),
        ])

    @Test func aTurnKeepsOrderAndLeavesThinkingOut() {
        let expected = """
            ## Prompt

            > Rename it
            >
            > and test

            ## Claude

            Looking.

            - **Read** `src/a.ts`
            - **Edit** `src/a.ts` (+2 −1) (failed)

            *Model changed to opus.*

            Done.
            """
        #expect(ConversationMarkdown.turn(turn) == expected)
        #expect(ConversationMarkdown.reply(of: turn) == "Looking.\n\nDone.")
    }

    @Test func aConversationStartsWithItsTitle() {
        let text = ConversationMarkdown.conversation(
            Conversation(sessionID: "s", turns: [turn, turn]), title: "Fix\nit")
        #expect(text.hasPrefix("# Fix it\n\n## Prompt\n\n> Rename it"))
        #expect(text.components(separatedBy: "## Prompt").count == 3)
        #expect(text.hasSuffix("Done.\n"))
    }

    @Test func fileNamesAreSafe() {
        #expect(ConversationMarkdown.fileName(forTitle: "Fix a/b: the  parser") == "Fix a b the parser.md")
        #expect(ConversationMarkdown.fileName(forTitle: " \n ") == "Conversation.md")
    }
}
