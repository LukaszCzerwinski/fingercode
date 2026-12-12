import Foundation
import Testing

@testable import EditorKit

@Suite struct LineScannerTests {
    @Test func findsLinesWithEveryTerminator() {
        let scanner = LineScanner(text: "ab\ncd\r\nef\rgh")
        #expect(scanner.line(at: 0) == LineSpan(start: 0, contentEnd: 2, end: 3))
        #expect(scanner.line(at: 2) == LineSpan(start: 0, contentEnd: 2, end: 3))
        #expect(scanner.line(at: 3) == LineSpan(start: 3, contentEnd: 5, end: 7))
        // Between the two characters of a CRLF pair still means the line that pair ends.
        #expect(scanner.line(at: 6) == LineSpan(start: 3, contentEnd: 5, end: 7))
        #expect(scanner.line(at: 7) == LineSpan(start: 7, contentEnd: 9, end: 10))
        #expect(scanner.line(at: 12) == LineSpan(start: 10, contentEnd: 12, end: 12))
        #expect(scanner.line(at: 99) == LineSpan(start: 10, contentEnd: 12, end: 12))
        #expect(scanner.line(at: -5) == LineSpan(start: 0, contentEnd: 2, end: 3))
    }

    @Test func emptyTextAndTrailingNewline() {
        #expect(LineScanner(text: "").line(at: 0) == LineSpan(start: 0, contentEnd: 0, end: 0))
        #expect(LineScanner(text: "a\n").line(at: 2) == LineSpan(start: 2, contentEnd: 2, end: 2))
        #expect(LineScanner(text: "\n\n").line(at: 1) == LineSpan(start: 1, contentEnd: 1, end: 2))
        #expect(LineScanner(text: "").lineEnding == "\n")
        #expect(LineScanner(text: "a\r\nb\n").lineEnding == "\r\n")
    }

    @Test func aSelectionEndingAtALineStartDoesNotTouchThatLine() {
        let scanner = LineScanner(text: "ab\ncd\nef")
        #expect(scanner.block(for: NSRange(location: 0, length: 3)) == LineSpan(start: 0, contentEnd: 2, end: 3))
        #expect(scanner.block(for: NSRange(location: 1, length: 3)) == LineSpan(start: 0, contentEnd: 5, end: 6))
        #expect(scanner.block(for: NSRange(location: 3, length: 0)) == LineSpan(start: 3, contentEnd: 5, end: 6))
    }

    @Test func blocksMergeWhenTheyShareLines() {
        let scanner = LineScanner(text: "a\nb\nc\nd")
        let cursors = [0, 2, 6].map { NSRange(location: $0, length: 0) }
        #expect(scanner.blocks(for: cursors, mergingAdjacent: false).count == 3)
        #expect(scanner.blocks(for: cursors, mergingAdjacent: true).map(\.start) == [0, 6])
        let same = [NSRange(location: 0, length: 0), NSRange(location: 1, length: 0)]
        #expect(scanner.blocks(for: same, mergingAdjacent: false).count == 1)
    }

    @Test func selectionsAreSortedClampedAndMerged() {
        let ranges = [
            NSRange(location: 8, length: 50), NSRange(location: 2, length: 3), NSRange(location: 4, length: 2),
        ]
        #expect(
            normalizedSelections(ranges, length: 10) == [
                NSRange(location: 2, length: 4), NSRange(location: 8, length: 2),
            ])
        #expect(normalizedSelections([], length: 3) == [NSRange(location: 0, length: 0)])
    }
}

@Suite struct ToggleCommentTests {
    private func toggle(_ marked: String, prefix: String = "//") -> String {
        Marked(marked).applying { EditCommands.toggleLineComment(in: $0, selections: $1, prefix: prefix) }.description
    }

    @Test func commentsAndUncommentsOneLine() {
        #expect(toggle("let a| = 1") == "// let a| = 1")
        #expect(toggle("// let a| = 1") == "let a| = 1")
        #expect(toggle("//let a| = 1") == "let a| = 1")
        #expect(toggle("    foo(|)") == "    // foo(|)")
        #expect(toggle("    // foo(|)") == "    foo(|)")
        #expect(toggle("x = 1|", prefix: "#") == "# x = 1|")
        #expect(toggle("-- select|", prefix: "--") == "select|")
    }

    @Test func emptyDocumentAndBlankLines() {
        #expect(toggle("|") == "// |")
        #expect(toggle("a\n|\nb") == "a\n// |\nb")
        #expect(toggle("    |") == "    // |")
        // Blank lines inside a selection are skipped and do not decide anything.
        #expect(toggle("«a\n\nb»") == "«// a\n\n// b»")
        #expect(toggle("«// a\n\n// b»") == "«a\n\nb»")
    }

    @Test func aBlockIsCommentedAtItsSharedIndentation() {
        #expect(toggle("«  if x {\n    y()\n  }»") == "«  // if x {\n  //   y()\n  // }»")
        #expect(toggle("«  // if x {\n  //   y()\n  // }»") == "«  if x {\n    y()\n  }»")
        // Mixed tabs and spaces share no indentation.
        #expect(toggle("«\ta\n  b»") == "«// \ta\n//   b»")
    }

    @Test func aPartlyCommentedBlockGetsCommentedAgain() {
        #expect(toggle("«// a\nb»") == "«// // a\n// b»")
    }

    @Test func firstAndLastLineWithAndWithoutTrailingNewline() {
        #expect(toggle("|a\nb") == "// |a\nb")
        #expect(toggle("a\nb|") == "a\n// b|")
        #expect(toggle("a\nb|\n") == "a\n// b|\n")
        #expect(toggle("a\nb\n|") == "a\nb\n// |")
        // A selection ending at the start of the last, empty line does not touch it.
        #expect(toggle("«a\nb\n»") == "«// a\n// b\n»")
    }

    @Test func crlfAndComposedCharacters() {
        #expect(toggle("«a\r\nb»\r\nc") == "«// a\r\n// b»\r\nc")
        #expect(toggle("«// a\r\n// b»\r\nc") == "«a\r\nb»\r\nc")
        #expect(toggle("👩‍💻 = é|") == "// 👩‍💻 = é|")
        #expect(toggle("// 👩‍💻 = é|") == "👩‍💻 = é|")
    }

    @Test func severalCursorsDecidePerRunOfLines() {
        #expect(toggle("|a\n// b\n|// c") == "// |a\n// b\n|c")
        #expect(toggle("a|b|c") == "// a|b|c")
    }

    @Test func theSelectionFollowsTheText() {
        #expect(toggle("ab«cd»ef") == "// ab«cd»ef")
        #expect(toggle("// «ab»") == "«ab»")
        // A cursor inside the token that is removed lands where the token was.
        #expect(toggle("  /|/ ab") == "  |ab")
    }
}

@Suite struct MoveAndDuplicateTests {
    private func move(_ marked: String, up: Bool) -> String {
        Marked(marked).applying { EditCommands.moveLines(in: $0, selections: $1, up: up) }.description
    }

    private func duplicate(_ marked: String) -> String {
        Marked(marked).applying { EditCommands.duplicateLines(in: $0, selections: $1) }.description
    }

    @Test func movesOneLine() {
        #expect(move("a\nb|b\nc", up: true) == "b|b\na\nc")
        #expect(move("a\nb|b\nc", up: false) == "a\nc\nb|b")
        #expect(move("a\n«bb»\nc", up: false) == "a\nc\n«bb»")
    }

    @Test func doesNothingAtTheEdges() {
        #expect(move("|a\nb", up: true) == "|a\nb")
        #expect(move("a\n|b", up: false) == "a\n|b")
        #expect(move("|", up: true) == "|")
        #expect(move("|", up: false) == "|")
        #expect(move("only|", up: false) == "only|")
        // With several cursors, one at the edge holds everything back.
        #expect(move("|a\nb\n|c", up: true) == "|a\nb\n|c")
    }

    @Test func theLastLineWithoutANewlineKeepsTheTextWellFormed() {
        #expect(move("a\n|b", up: true) == "|b\na")
        #expect(move("|a\nb", up: false) == "b\n|a")
        // The empty line after a trailing newline is a line like any other.
        #expect(move("a|\n", up: false) == "\na|")
        #expect(move("a\n|", up: true) == "|\na")
    }

    @Test func movesAMultiLineSelectionAsOneBlock() {
        #expect(move("a\n«b\nc»\nd", up: true) == "«b\nc»\na\nd")
        #expect(move("a\n«b\nc»\nd", up: false) == "a\nd\n«b\nc»")
        // The selection ends at the start of `d`, which is not part of the block.
        #expect(move("a\n«b\nc\n»d", up: true) == "«b\nc\n»a\nd")
        #expect(move("a\n«b\nc\n»d\ne", up: false) == "a\nd\n«b\nc\n»e")
        #expect(move("a\n«b\n»c", up: false) == "a\nc\n«b»")
    }

    @Test func crlfTerminatorsStayInPlace() {
        #expect(move("a\r\n|b\r\nc", up: true) == "|b\r\na\r\nc")
        #expect(move("a\r\n|b\r\nc", up: false) == "a\r\nc\r\n|b")
        #expect(move("a\r\nb|\n", up: false) == "a\r\n\nb|")
    }

    @Test func composedCharactersMoveWhole() {
        #expect(move("é\n👩‍💻|x\nz", up: true) == "👩‍💻|x\né\nz")
        #expect(move("👩‍💻|x\né", up: false) == "é\n👩‍💻|x")
    }

    @Test func severalCursorsMoveTheirOwnLines() {
        #expect(move("a\n|b\nc\n|d\ne", up: true) == "|b\na\n|d\nc\ne")
        #expect(move("a\n|b\nc\n|d\ne", up: false) == "a\nc\n|b\ne\n|d")
        // Cursors on neighbouring lines move as one block.
        #expect(move("a\n|b\n|c\nd", up: true) == "|b\n|c\na\nd")
        #expect(move("a\n|b\n|c\nd", up: false) == "a\nd\n|b\n|c")
    }

    @Test func duplicatesLines() {
        #expect(duplicate("a|b") == "ab\na|b")
        #expect(duplicate("a|b\n") == "ab\na|b\n")
        #expect(duplicate("|") == "\n|")
        #expect(duplicate("x\n|") == "x\n\n|")
        #expect(duplicate("a\n«b\nc»\nd") == "a\nb\nc\n«b\nc»\nd")
        #expect(duplicate("«a\n»b") == "a\n«a\n»b")
    }

    @Test func duplicatesWithCrlfAndComposedCharacters() {
        #expect(duplicate("a|\r\nb") == "a\r\na|\r\nb")
        #expect(duplicate("a\r\nb|") == "a\r\nb\r\nb|")
        #expect(duplicate("👩‍💻é|") == "👩‍💻é\n👩‍💻é|")
    }

    /// Text that mixes old Mac line endings (a lone `\r`) with others: an edit must never put a `\r` directly
    /// before a `\n`, because the two would become one line break and join two lines.
    @Test func neverFusesALoneCarriageReturnWithALineFeed() {
        // Moving `b` below the empty line would leave "a\r" + "\n": nothing happens instead.
        #expect(move("a\r|b\n\nc", up: false) == "a\r|b\n\nc")
        #expect(move("x\ra\n|\nc", up: true) == "x\ra\n|\nc")
        // Proper CRLF text is not affected.
        #expect(move("a\r\n|b\nc", up: true) == "|b\r\na\nc")
        // Duplicating the last, empty line picks a line ending that does not fuse.
        #expect(duplicate("a\nb\r|") == "a\nb\r\r\n|")
        #expect(duplicate("a\r|") == "a\r\r|")
        let lines = { (text: String) in
            LineScanner(text: text as NSString).lines(in: LineSpan(start: 0, contentEnd: 0, end: .max)).count
        }
        #expect(lines("a\nb\r\r\n") == 4)
    }

    @Test func duplicatesEachCursorLineOnce() {
        #expect(duplicate("|a\n|b") == "a\n|a\nb\n|b")
        #expect(duplicate("|a|a\nb") == "aa\n|a|a\nb")
    }
}
