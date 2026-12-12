import TerminalKit
import Testing

@testable import ClaudeBridge

@Suite struct PromptSuggestionTests {
    private func row(_ runs: StyledRow.Run...) -> StyledRow { StyledRow(runs) }
    private let edge = StyledRow([.init("────────────────────────────────", isFaint: true)])
    private let hint = StyledRow([.init("  ? for shortcuts", isFaint: true)])

    private func screen(_ input: StyledRow...) -> [StyledRow] {
        [row(.init("⏺ Done. The tests pass.")), row(.init("")), edge] + input + [edge, hint]
    }

    @Test func readsTheFaintTextOfAnEmptyInputLine() {
        let rows = screen(row(.init("❯ "), .init("run the tests again", isFaint: true)))
        #expect(PromptSuggestion.read(screen: rows) == "run the tests again")
    }

    @Test func readsItInsideABoxAndWithANonBreakingSpace() {
        let rows = screen(row(.init("│ >\u{A0}"), .init("commit this", isFaint: true), .init("          │")))
        #expect(PromptSuggestion.read(screen: rows) == "commit this")
    }

    @Test func whatTheUserTypedIsNotASuggestion() {
        let rows = screen(row(.init("❯ run the tests again")))
        #expect(PromptSuggestion.read(screen: rows) == nil)
        #expect(PromptSuggestion.read(screen: rows, candidate: "something else") == nil)
    }

    @Test func anEmptyInputLineHasNone() {
        #expect(PromptSuggestion.read(screen: screen(row(.init("❯ ")))) == nil)
        #expect(PromptSuggestion.read(screen: []) == nil)
    }

    @Test func textThatMatchesTheHelpersLastMessageCountsWithoutBeingFaint() {
        let rows = screen(row(.init("❯ now update the changelog")))
        #expect(
            PromptSuggestion.read(screen: rows, candidate: " now update the changelog\n")
                == "now update the changelog")
        // A narrow terminal shows the start of it.
        let cut = screen(row(.init("❯ now update the cha")))
        #expect(
            PromptSuggestion.read(screen: cut, candidate: "now update the changelog") == "now update the changelog")
    }

    @Test func aSuggestionThatWrapsIsReadWhole() {
        let rows = screen(
            row(.init("❯ "), .init("add a test for the empty", isFaint: true)),
            row(.init("  ledger case", isFaint: true)))
        #expect(PromptSuggestion.read(screen: rows) == "add a test for the empty ledger case")
    }

    @Test func theExampleOfANewSessionIsNotOffered() {
        let rows = screen(row(.init("❯ "), .init("Try \"fix lint errors\"", isFaint: true)))
        #expect(PromptSuggestion.read(screen: rows) == nil)
    }

    @Test func theInputLineIsTheLowestOne() {
        let rows =
            [row(.init("> an earlier prompt", isFaint: true))]
            + screen(row(.init("❯ "), .init("push the branch", isFaint: true)))
        #expect(PromptSuggestion.read(screen: rows) == "push the branch")
    }

    @Test func onlyOneShortLineCanBeASuggestion() {
        #expect(PromptSuggestion.isPlausible("run the tests"))
        #expect(!PromptSuggestion.isPlausible("two\nlines"))
        #expect(!PromptSuggestion.isPlausible("_(no suggestion)_"))
        #expect(!PromptSuggestion.isPlausible(String(repeating: "a", count: 400)))
    }

    /// The rows of a real session (Claude Code 2.1.346) after a turn, as the terminal holds them.
    @Test func readsTheInputLineOfARealSession() {
        let grey = StyledRow.Run("❯ Propose one tiny improvement to hello.sh", isFaint: false)
        let rows: [StyledRow] = [
            row(grey), row(.init("")),
            row(.init("⏺ Add a shebang check.")), row(.init("")),
            row(.init("✻ Cogitated for 5s · done 5:05 PM", isFaint: true)), row(.init("")),
            row(.init("────────────────────────────────────────", isFaint: true)),
            row(
                .init("❯\u{A0}"), .init("Make that change to hello.sh", isFaint: true),
                // Cells the program never wrote to.
                .init(String(repeating: "\0", count: 12))),
            row(.init("────────────────────────────────────────", isFaint: true)),
            row(.init("  ⏸ manual mode on · ← 5 agents", isFaint: true), .init("        49936 tokens")),
            row(.init("")),
        ]
        #expect(PromptSuggestion.read(screen: rows) == "Make that change to hello.sh")
    }
}
