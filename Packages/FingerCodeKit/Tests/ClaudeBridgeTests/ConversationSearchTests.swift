import Testing

@testable import ClaudeBridge

@Suite struct ConversationSearchTests {
    private static let hiddenResult = ToolResult(text: "parser")

    private let conversation = Conversation(
        sessionID: "s",
        turns: [
            Turn(
                id: "t1", prompt: Prompt(text: "Rename the Parser"),
                items: [
                    .text(id: "a", markdown: "The `parser` lives in **parser.swift**."),
                    .tool(
                        ToolCall(
                            id: "b", name: "Read", target: "src/Parser.swift",
                            input: "{ \"file_path\" : \"src/Parser.swift\" }", result: Self.hiddenResult)),
                    .thinking(id: "c", text: "parser parser"),
                ]),
            Turn(id: "t2", prompt: Prompt(text: "Run the tests"), items: [.text(id: "d", markdown: "All green.")]),
            Turn(
                id: "t3", prompt: Prompt(text: "Résumé the work"),
                items: [.marker(Marker(id: "e", kind: .apiError(message: "parser overloaded")))]),
        ])

    @Test func countsOccurrencesIncludingCollapsedRows() {
        let hits = ConversationSearch.hits(for: "parser", in: conversation)
        // Prompt 1, reply 2, tool summary 1, then collapsed: the tool's input 1 and result 1, thinking 2.
        #expect(hits == [.init(turnID: "t1", count: 8), .init(turnID: "t3", count: 1)])
    }

    @Test func namesTheCollapsedRowsThatHoldAMatch() {
        let turn = conversation.turns[0]
        #expect(ConversationSearch.rowsToExpand(for: "parser", in: turn) == ["b", "c"])
        #expect(ConversationSearch.rowsToExpand(for: "lives in", in: turn).isEmpty)
        #expect(ConversationSearch.rowsToExpand(for: " ", in: turn).isEmpty)
    }

    @Test func ignoresCaseAccentsAndSurroundingSpace() {
        #expect(ConversationSearch.hits(for: "  resume ", in: conversation).map(\.turnID) == ["t3"])
        #expect(ConversationSearch.hits(for: "GREEN", in: conversation).map(\.turnID) == ["t2"])
    }

    @Test func anEmptyQueryFindsNothing() {
        #expect(ConversationSearch.hits(for: "   ", in: conversation).isEmpty)
        #expect(ConversationSearch.ranges(of: "", in: "abc").isEmpty)
    }

    @Test func rangesDoNotOverlap() {
        #expect(ConversationSearch.ranges(of: "aa", in: "aaaaa").count == 2)
    }

    @Test func aScopeNarrowsWhereToLook() {
        let edit = FileEdit(
            path: "src/Parser.swift", addedLines: 1,
            hunks: [.init(oldStart: 1, newStart: 1, lines: ["+let parser = Parser()"])])
        let scoped = Conversation(
            sessionID: "s",
            turns: [
                Turn(
                    id: "t1", prompt: Prompt(text: "Fix the parser"),
                    items: [
                        .thinking(id: "th", text: "parser"),
                        .tool(
                            ToolCall(id: "e", name: "Edit", target: "src/Parser.swift", input: "parser", fileEdit: edit)
                        ),
                        .tool(ToolCall(id: "b", name: "Bash", target: "make", result: ToolResult(text: "parser ok"))),
                        .text(id: "a", markdown: "The parser works."),
                    ])
            ])
        func count(_ scope: ConversationSearch.Scope) -> Int {
            ConversationSearch.hits(for: "parser", in: scoped, scope: scope).first?.count ?? 0
        }
        #expect(count(.prompts) == 1)
        #expect(count(.replies) == 1)
        // The edit's path in its summary, its changed line (twice), and the other call's result.
        #expect(count(.tools) == 4)
        // The edited file's path and the changed line (twice).
        #expect(count(.edits) == 3)
        let turn = scoped.turns[0]
        #expect(ConversationSearch.rowsToExpand(for: "parser", in: turn, scope: .edits) == ["e"])
        #expect(ConversationSearch.rowsToExpand(for: "parser", in: turn, scope: .tools) == ["e", "b"])
        #expect(ConversationSearch.rowsToExpand(for: "parser", in: turn, scope: .prompts).isEmpty)
        #expect(ConversationSearch.rowsToExpand(for: "parser", in: turn) == ["th", "e", "b"])
    }
}
