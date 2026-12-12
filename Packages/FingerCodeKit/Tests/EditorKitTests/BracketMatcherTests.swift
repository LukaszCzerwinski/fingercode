import Foundation
import Testing

@testable import EditorKit

@MainActor
@Suite struct BracketMatcherTests {
    /// The matched pair for the cursor written as `|`, as (near, far) offsets into the text without the marker.
    private func match(_ marked: String) -> [Int]? {
        let content = Marked(marked)
        let pair = BracketMatcher.match(in: content.text as NSString, cursor: content.selections[0].location)
        return pair.map { [$0.near, $0.far] }
    }

    @Test func matchesTheBracketBeforeOrAfterTheCursor() {
        #expect(match("|(a)") == [0, 2])
        #expect(match("(|a)") == [0, 2])
        #expect(match("(a|)") == [2, 0])
        #expect(match("(a)|") == [2, 0])
        #expect(match("[a]|") == [2, 0])
        #expect(match("{|}") == [0, 1])
        #expect(match("a|b") == nil)
        #expect(match("|") == nil)
        #expect(match("(|") == nil)
        #expect(match(")|") == nil)
    }

    @Test func respectsNestingAndBracketKinds() {
        #expect(match("|((a)(b))") == [0, 7])
        #expect(match("((a)(b))|") == [7, 0])
        #expect(match("(|(a)(b))") == [0, 7])
        #expect(match("([)]|") == [3, 1])
        #expect(match("|{ [ } ]") == [0, 4])
        // The bracket before the cursor wins; if it has no partner, the one after is tried.
        #expect(match("(a)|(b)") == [2, 0])
        #expect(match(")|(b)") == [1, 3])
    }

    @Test func worksAcrossLinesAndComposedCharacters() {
        #expect(match("f(\r\n  👩‍💻,\n  é\n)|") == [17, 1])
        #expect(match("|[😀]") == [0, 3])
    }

    @Test func givesUpBeyondTheScanLimit() {
        let filler = String(repeating: "x", count: BracketMatcher.scanLimit)
        #expect(match("|(" + filler.dropLast() + ")") == [0, BracketMatcher.scanLimit])
        #expect(match("|(" + filler + ")") == nil)
        #expect(match("(" + filler.dropLast() + ")|") == [BracketMatcher.scanLimit, 0])
        #expect(match("(" + filler + ")|") == nil)
    }

    @Test func aSyntaxTreeSkipsBracketsInStringsAndComments() {
        let editor = EditorHarness("f(\")\", x) // )\n|", language: "swift")
        defer { editor.close() }
        func pair(at cursor: Int) -> [Int]? {
            editor.select([NSRange(location: cursor, length: 0)])
            return editor.controller.bracketPair().map { [$0.near, $0.far] }
        }
        // Plain counting would stop at the parenthesis inside the string.
        #expect(pair(at: 1) == [1, 8])
        #expect(pair(at: 9) == [8, 1])
        #expect(BracketMatcher.match(in: editor.text as NSString, cursor: 1).map(\.far) == 3)
        // A bracket inside a string or comment is matched as plain text.
        #expect(pair(at: 4) == [3, 1])
        // The one in the comment has no partner of its own in plain text either.
        #expect(pair(at: 14) == nil)
    }

    @Test func interpolationFallsBackToPlainText() {
        let editor = EditorHarness("print(\"a \\(b) c\")|", language: "swift")
        defer { editor.close() }
        #expect(editor.controller.bracketPair().map { [$0.near, $0.far] } == [16, 5])
        editor.select([NSRange(location: 13, length: 0)])
        // The closing parenthesis of `\\(b)` pairs with the one in `\\(`, not with the call's.
        #expect(editor.controller.bracketPair().map { [$0.near, $0.far] } == [12, 10])
    }

    @Test func onlyASingleCursorGetsAMatch() {
        let editor = EditorHarness("(a)", language: "swift")
        defer { editor.close() }
        editor.select([NSRange(location: 0, length: 1)])
        #expect(editor.controller.bracketPair() == nil)
        editor.select([NSRange(location: 0, length: 0), NSRange(location: 3, length: 0)])
        #expect(editor.controller.bracketPair() == nil)
        editor.select([NSRange(location: 3, length: 0)])
        #expect(editor.controller.bracketPair() != nil)
    }

    @Test func theMatchIsDrawnAndFollowsEdits() throws {
        let editor = EditorHarness("f(a)|\n", language: "swift")
        defer { editor.close() }
        let decorations = try #require(editor.controller.decorations)
        editor.controller.updateDecorations()
        #expect(decorations.content.brackets == [NSRange(location: 1, length: 1), NSRange(location: 3, length: 1)])
        editor.controller.textView.insertText("x")
        editor.controller.updateDecorations()
        #expect(decorations.content.brackets.isEmpty)
        editor.undo()
        editor.controller.updateDecorations()
        #expect(decorations.content.brackets.count == 2)
        // Without a language there is no tree; plain matching still works.
        let plain = EditorHarness("[1, 2]|", language: nil)
        defer { plain.close() }
        plain.controller.updateDecorations()
        #expect(plain.controller.decorations?.content.brackets.count == 2)
    }

    @Test func bracketsOutsideTheVisibleTextAreNotDrawn() throws {
        let body = String(repeating: "  x\n", count: 600)
        let editor = EditorHarness("{|\n" + body + "}", language: nil)
        defer { editor.close() }
        editor.controller.updateDecorations()
        #expect(editor.controller.bracketPair() != nil)
        #expect(editor.controller.decorations?.content.brackets == [NSRange(location: 0, length: 1)])
    }
}
