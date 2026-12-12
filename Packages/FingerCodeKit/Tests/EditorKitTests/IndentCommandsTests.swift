import Foundation
import Testing

@testable import EditorKit

@Suite struct NewlineTests {
    private func newline(_ marked: String, style: IndentStyle = .spaces(4), language: String? = "swift") -> String {
        Marked(marked).applying {
            EditCommands.insertNewline(in: $0, selections: $1, style: style, languageID: language)
        }.description
    }

    @Test func keepsTheIndentation() {
        #expect(newline("|") == "\n|")
        #expect(newline("abc|") == "abc\n|")
        #expect(newline("    abc|") == "    abc\n    |")
        #expect(newline("\tabc|def") == "\tabc\n\t|def")
        #expect(newline("    abc|\nnext") == "    abc\n    |\nnext")
    }

    @Test func aCursorInsideTheIndentationKeepsOnlyWhatIsBeforeIt() {
        #expect(newline("  |  abc") == "  \n  |  abc")
        #expect(newline("|    abc") == "\n|    abc")
    }

    @Test func indentsOneLevelAfterAnOpeningBracket() {
        #expect(newline("func f() {|") == "func f() {\n    |")
        #expect(newline("  let a = [|") == "  let a = [\n      |")
        #expect(newline("call(|", style: .tab) == "call(\n\t|")
        #expect(newline("if x {  |") == "if x {  \n    |")
        #expect(newline("if x {|", style: .spaces(2)) == "if x {\n  |")
        // Only the last character before the cursor counts.
        #expect(newline("f() { g() }|") == "f() { g() }\n|")
    }

    @Test func splitsABracketPairOntoThreeLines() {
        #expect(newline("  f {|}") == "  f {\n      |\n  }")
        #expect(newline("[|]") == "[\n    |\n]")
        #expect(newline("(| )") == "(\n    |\n )")
        // A different closing bracket is not this bracket's partner.
        #expect(newline("{|]") == "{\n    |]")
    }

    @Test func aTrailingColonIndentsOnlyInPython() {
        #expect(newline("def f():|", language: "python") == "def f():\n    |")
        #expect(newline("    if x:  |", language: "python") == "    if x:  \n        |")
        #expect(newline("case a:|", language: "swift") == "case a:\n|")
        #expect(newline("x = {1: 2}|", language: "python") == "x = {1: 2}\n|")
    }

    @Test func replacesTheSelection() {
        #expect(newline("  ab«cd»ef") == "  ab\n  |ef")
        #expect(newline("  a«b\n    c»d") == "  a\n  |d")
    }

    @Test func usesTheDocumentsLineEnding() {
        #expect(newline("a\r\n  b|") == "a\r\n  b\r\n  |")
        #expect(newline("a\r\n{|}") == "a\r\n{\r\n    |\r\n}")
    }

    @Test func neverFusesALoneCarriageReturnWithALineFeed() {
        // The document's line ending is "\n", but right after a lone "\r" that would make a CRLF pair.
        #expect(newline("a\nx\r|y") == "a\nx\r\r\n|y")
        #expect(newline("x\r|y\r") == "x\r\r|y\r")
        // And a "\r" right before a "\n" would too.
        #expect(newline("a\r«b»\nc") == "a\r\r\n|\nc")
    }

    @Test func everyCursorGetsItsOwnIndentation() {
        #expect(newline("  a|\n    b|") == "  a\n  |\n    b\n    |")
        #expect(newline("{|\n  x|") == "{\n    |\n  x\n  |")
    }

    @Test func composedCharactersBeforeTheCursor() {
        #expect(newline("  👩‍💻é|") == "  👩‍💻é\n  |")
    }
}

@Suite struct TabTests {
    private func tab(_ marked: String, style: IndentStyle = .spaces(4)) -> String {
        Marked(marked).applying { EditCommands.insertTab(in: $0, selections: $1, style: style) }.description
    }

    private func outdent(_ marked: String, style: IndentStyle = .spaces(4)) -> String {
        Marked(marked).applying { EditCommands.outdentLines(in: $0, selections: $1, style: style) }.description
    }

    @Test func indentStyleUnits() {
        #expect(IndentStyle.spaces(2).unit == "  ")
        #expect(IndentStyle.tab.unit == "\t")
        #expect(IndentStyle.spaces(0).width == 1)
        #expect(IndentStyle.spaces(99).width == 16)
    }

    @Test func insertsSpacesToTheNextStop() {
        #expect(tab("|") == "    |")
        #expect(tab("a|") == "a   |")
        #expect(tab("abcd|") == "abcd    |")
        #expect(tab("abcde|f") == "abcde   |f")
        #expect(tab("ab|", style: .spaces(2)) == "ab  |")
        #expect(tab("x\nab|") == "x\nab  |")
        // A tab already on the line counts up to its stop; a surrogate pair counts once.
        #expect(tab("\ta|") == "\ta   |")
        #expect(tab("😀|") == "😀   |")
    }

    @Test func insertsATabCharacter() {
        #expect(tab("a|b", style: .tab) == "a\t|b")
        #expect(tab("|", style: .tab) == "\t|")
    }

    @Test func replacesASelectionWithinOneLine() {
        #expect(tab("a«bc»d") == "a   |d")
        #expect(tab("a|b|c", style: .tab) == "a\t|b\t|c")
    }

    @Test func indentsTheLinesOfAMultiLineSelection() {
        #expect(tab("«a\nb»") == "«    a\n    b»")
        #expect(tab("a«a\n\nb»b", style: .tab) == "\ta«a\n\n\tb»b")
        #expect(tab("«a\r\nb»\r\nc") == "«    a\r\n    b»\r\nc")
        // The line the selection merely ends at the start of is left alone.
        #expect(tab("«a\nb\n»c") == "«    a\n    b\n»c")
    }

    @Test func outdentsOneLevel() {
        #expect(outdent("    a|") == "a|")
        #expect(outdent("      a|") == "  a|")
        #expect(outdent("  a|") == "a|")
        #expect(outdent("\t\ta|") == "\ta|")
        #expect(outdent("\ta|", style: .tab) == "a|")
        #expect(outdent("    a|", style: .spaces(2)) == "  a|")
        #expect(outdent("a|") == "a|")
        #expect(outdent("|") == "|")
    }

    @Test func outdentsEveryTouchedLineAndClampsTheSelection() {
        #expect(outdent("«    a\n  b\nc»") == "«a\nb\nc»")
        #expect(outdent("  |  a") == "|a")
        #expect(outdent("    «a\r\n    b»") == "«a\r\nb»")
        #expect(outdent("    a|\n    b\n    c|") == "a|\n    b\nc|")
    }

    @Test func outdentNeverFusesALoneCarriageReturnWithALineFeed() {
        // Emptying the blank line would leave "a\r" directly before "\n".
        #expect(outdent("a\r  |\nb") == "a\r  |\nb")
        #expect(outdent("a\r\n  |\nb") == "a\r\n|\nb")
    }

    @Test func indentAndOutdentAreInverse() {
        let start = Marked("«a\n  b\n\tc»")
        let indented = start.applying { EditCommands.indentLines(in: $0, selections: $1, style: .spaces(4)) }
        #expect(indented.description == "«    a\n      b\n    \tc»")
        let back = indented.applying { EditCommands.outdentLines(in: $0, selections: $1, style: .spaces(4)) }
        #expect(back == start)
    }
}
