import Testing

@testable import ClaudeBridge

@Suite struct TerminalDialogTests {
    private let trust = [
        "────────────────────────────────────────────",
        " Accessing workspace:",
        "",
        " /private/tmp/demo",
        "",
        " Quick safety check: Is this a project you created or",
        " one you trust?",
        "",
        " Security guide",
        "",
        " ❯ No, exit",
        "   Yes, I trust this folder",
        "",
        " enter to confirm · esc to cancel",
        "",
    ]

    @Test func readsTheTrustDialog() throws {
        let dialog = try #require(TerminalDialog(screen: trust))
        #expect(dialog.options.map(\.label) == ["No, exit", "Yes, I trust this folder"])
        #expect(dialog.options.map(\.isSelected) == [true, false])
        #expect(dialog.text.first == "Accessing workspace:")
        #expect(dialog.text.contains("/private/tmp/demo"))
        #expect(dialog.hint == "enter to confirm · esc to cancel")
        #expect(dialog.canCancel)
    }

    @Test func choosingMovesTheSelectionThenConfirms() throws {
        let dialog = try #require(TerminalDialog(screen: trust))
        #expect(dialog.keys(choosing: 1) == ["\u{1B}[B", "\r"])
        #expect(dialog.keys(choosing: 0) == ["\r"])
        #expect(dialog.keys(choosing: 7).isEmpty)
    }

    @Test func readsNumberedOptionsInABoxWithDetails() throws {
        let dialog = try #require(
            TerminalDialog(screen: [
                "╭──────────────────────────────────────────╮",
                "│ Bash command                             │",
                "│   rm -rf build                           │",
                "│ Do you want to proceed?                  │",
                "│   1. Yes                                 │",
                "│ ❯ 2. Yes, and don't ask again            │",
                "│      for this folder                     │",
                "│   3. No, and tell Claude what to do      │",
                "╰──────────────────────────────────────────╯",
            ]))
        #expect(dialog.options.map(\.label) == ["Yes", "Yes, and don't ask again", "No, and tell Claude what to do"])
        #expect(dialog.options[1].detail == "for this folder")
        #expect(dialog.options[1].isSelected)
        #expect(dialog.text.last == "Do you want to proceed?")
        #expect(dialog.keys(choosing: 0) == ["\u{1B}[A", "\r"])
        #expect(dialog.keys(choosing: 2) == ["\u{1B}[B", "\r"])
        #expect(!dialog.canCancel)
    }

    @Test func anOrdinaryPromptIsNoDialog() {
        #expect(
            TerminalDialog(screen: ["● Done.", "", "──────────", "❯ fix the bug", "──────────", "  ? for shortcuts"])
                == nil)
        #expect(TerminalDialog(screen: ["> ", ""]) == nil)
        #expect(TerminalDialog(screen: []) == nil)
        #expect(TerminalDialog(screen: ["plain output", "more output"]) == nil)
    }
}
