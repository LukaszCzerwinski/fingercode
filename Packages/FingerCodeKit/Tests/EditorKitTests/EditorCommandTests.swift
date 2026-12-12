import AppKit
import Testing

@testable import EditorKit

/// The editing commands through the real text view: text, selections, undo and key handling.
@MainActor
@Suite struct EditorCommandTests {
    @Test func toggleCommentUsesTheLanguagesToken() {
        for (language, expected) in [("swift", "// a|"), ("python", "# a|"), ("sql", "-- a|"), ("bash", "# a|")] {
            let editor = EditorHarness("a|", language: language)
            defer { editor.close() }
            editor.controller.toggleLineComment()
            #expect(editor.marked == expected)
        }
    }

    @Test(arguments: ["html", "css", "markdown", "json", "text", nil] as [String?])
    func toggleCommentDoesNothingWithoutALineCommentToken(language: String?) {
        let editor = EditorHarness("a|", language: language)
        defer { editor.close() }
        editor.controller.toggleLineComment()
        #expect(editor.marked == "a|")
        #expect(editor.controller.textView.undoManager?.canUndo == false)
    }

    @Test func everyLanguageWithATokenIsKnown() {
        #expect(Language.lineComment(forID: "swift") == "//")
        #expect(Language.detect(for: URL(fileURLWithPath: "/x/a.py")).lineComment == "#")
        #expect(Language.detect(for: URL(fileURLWithPath: "/x/a.html")).lineComment == nil)
        #expect(Language.lineComment(forID: nil) == nil)
        #expect(Language.lineComment(forID: "no-such-language") == nil)
    }

    @Test func eachCommandIsOneUndoStepThatRestoresTextAndSelection() throws {
        let source = "func f() {\r\n    a👩‍💻\n  «b\n\tc»\n}\n"
        let commands: [(String, (CodeEditorController) -> Void)] = [
            ("comment", { $0.toggleLineComment() }),
            ("move up", { $0.moveLinesUp() }),
            ("move down", { $0.moveLinesDown() }),
            ("duplicate", { $0.duplicateLines() }),
            ("newline", { $0.insertIndentedNewline() }),
            ("tab", { $0.insertTabOrIndent() }),
            ("indent", { $0.indentLines() }),
            ("outdent", { $0.outdentLines() }),
        ]
        for (name, command) in commands {
            let editor = EditorHarness(source, language: "swift")
            defer { editor.close() }
            let undoManager = try #require(editor.controller.textView.undoManager)
            let before = editor.marked
            command(editor.controller)
            let after = editor.marked
            #expect(after != before, "\(name) changed nothing")
            #expect(undoManager.undoCount == 1, "\(name) is not one undo step")
            editor.undo()
            #expect(editor.marked == before, "undo of \(name)")
            #expect(!undoManager.canUndo)
            editor.redo()
            #expect(editor.marked == after, "redo of \(name)")
            editor.undo()
            #expect(editor.marked == before, "second undo of \(name)")
        }
    }

    @Test func commandsDoNotMergeWithTypingInTheUndoHistory() throws {
        let editor = EditorHarness("ab|", language: "swift")
        defer { editor.close() }
        let undoManager = try #require(editor.controller.textView.undoManager)
        editor.controller.textView.insertText("c")
        editor.controller.duplicateLines()
        editor.controller.textView.insertText("d")
        #expect(editor.marked == "abc\nabcd|")
        #expect(undoManager.undoCount == 3)
        editor.undo()
        #expect(editor.text == "abc\nabc")
        editor.undo()
        #expect(editor.marked == "abc|")
        editor.undo()
        #expect(editor.text == "ab")
        editor.redo()
        editor.redo()
        #expect(editor.marked == "abc\nabc|")
    }

    @Test func undoSelectionsOfAnOverwrittenStepAreForgotten() {
        let editor = EditorHarness("a\n|b", language: "swift")
        defer { editor.close() }
        editor.controller.moveLinesUp()
        editor.undo()
        #expect(editor.marked == "a\n|b")
        // A different edit now sits at the same undo depth; its undo must not use the old selections.
        editor.select([NSRange(location: 0, length: 0)])
        editor.controller.textView.insertText("x")
        editor.undo()
        #expect(editor.text == "a\nb")
        #expect(editor.controller.undoSelections.isEmpty)
    }

    /// Undo used to crash here: the highlighter asked for the visible range while the text view's line table
    /// was still one edit behind, and got a range past the end of the shortened text.
    @Test func undoingTypingAtTheEndOfAShortDocumentDoesNotCrash() throws {
        let editor = EditorHarness("let a = 1|", language: "swift")
        defer { editor.close() }
        editor.controller.textView.insertText("\nlet b = 2")
        editor.controller.textView.insertText("3")
        editor.undo()
        editor.undo()
        #expect(editor.text == "let a = 1")
        editor.redo()
        editor.redo()
        #expect(editor.text == "let a = 1\nlet b = 23")
        // Everything visible is coloured again once undo has finished.
        let storage = try #require(editor.controller.textView.textStorage)
        let keyword = storage.attribute(.foregroundColor, at: 10, effectiveRange: nil) as? NSColor
        let name = storage.attribute(.foregroundColor, at: 14, effectiveRange: nil) as? NSColor
        #expect(keyword != nil && keyword != name)
    }

    /// Undo used to crash here too, inside the text view: with the cursor scrolled out of view it laid out
    /// lines to scroll to it while its line table was behind the text.
    @Test func undoWithTheCursorScrolledOutOfViewDoesNotCrash() {
        let text = (1...300).map { "line \($0)" }.joined(separator: "\n")
        let editor = EditorHarness(text, language: "swift")
        defer { editor.close() }
        editor.controller.goTo(line: 300, column: 99)
        editor.controller.textView.insertText("\nlast\nlines\n")
        editor.controller.textView.insertText("x")
        // Leave the view scrolled to the end and put the cursor on the first line.
        editor.select([NSRange(location: 0, length: 0)])
        editor.undo()
        editor.undo()
        #expect(editor.text == text)
        editor.select([NSRange(location: 0, length: 0)])
        editor.redo()
        editor.redo()
        #expect(editor.text == text + "\nlast\nlines\nx")
    }

    /// With several cursors, typing over a selection used to leave the later cursors too far right, and
    /// the next key press crashed on a cursor past the end of the text.
    @Test func typingOverASelectionWithSeveralCursorsKeepsThemInPlace() {
        let editor = EditorHarness("«ab»c de|f", language: nil)
        defer { editor.close() }
        editor.controller.textView.insertText("XYZ")
        #expect(editor.marked == "XYZ|c deXYZ|f")
        editor.controller.textView.insertText("!")
        #expect(editor.marked == "XYZ!|c deXYZ!|f")
        let end = EditorHarness("«abcdef»gh|", language: nil)
        defer { end.close() }
        end.controller.textView.insertText("X")
        end.controller.textView.insertText("Y")
        #expect(end.marked == "XY|ghXY|")
    }

    @Test func anEditOutsideTheTextIsRefused() {
        let editor = EditorHarness("abc|", language: nil)
        defer { editor.close() }
        editor.controller.textView.replaceCharacters(in: NSRange(location: 7, length: 0), with: "x")
        editor.controller.textView.replaceCharacters(in: NSRange(location: 2, length: 5), with: "x")
        #expect(editor.text == "abc")
        #expect(
            editor.controller.apply(TextEdit(range: NSRange(location: 2, length: 5), replacement: "x", selections: []))
                == false)
        #expect(editor.marked == "abc|")
    }

    /// The column used to be clamped one short on a last line without a newline, and landed inside a CRLF pair.
    @Test func goToReachesTheEndOfAnyLine() {
        let editor = EditorHarness("one\r\ntwo\nthree", language: nil)
        defer { editor.close() }
        editor.controller.goTo(line: 3, column: 99)
        #expect(editor.marked == "one\r\ntwo\nthree|")
        editor.controller.goTo(line: 1, column: 99)
        #expect(editor.marked == "one|\r\ntwo\nthree")
        editor.controller.goTo(line: 2, column: 99)
        #expect(editor.marked == "one\r\ntwo|\nthree")
    }

    @Test func aCommandReportsOneTextChange() {
        let editor = EditorHarness("«a\nb\nc»", language: "swift")
        defer { editor.close() }
        var changes: [String] = []
        editor.controller.onTextChange = { changes.append($0) }
        editor.controller.toggleLineComment()
        #expect(changes == ["// a\n// b\n// c"])
    }

    @Test func commandsOnAnEmptyDocument() {
        let editor = EditorHarness("", language: "swift")
        defer { editor.close() }
        editor.controller.moveLinesUp()
        editor.controller.moveLinesDown()
        editor.controller.outdentLines()
        editor.controller.indentLines()
        #expect(editor.marked == "|")
        #expect(editor.controller.textView.undoManager?.canUndo == false)
        editor.controller.duplicateLines()
        #expect(editor.marked == "\n|")
        editor.controller.insertIndentedNewline()
        editor.controller.insertTabOrIndent()
        editor.controller.toggleLineComment()
        #expect(editor.marked == "\n\n    // |")
    }

    @Test func indentStyleIsUsedByTabAndReturn() {
        let editor = EditorHarness("{|", language: "swift")
        defer { editor.close() }
        #expect(editor.controller.indentStyle == .spaces(4))
        editor.controller.indentStyle = .tab
        editor.controller.insertIndentedNewline()
        editor.controller.insertTabOrIndent()
        #expect(editor.marked == "{\n\t\t|")
        editor.controller.indentStyle = .spaces(2)
        editor.controller.outdentLines()
        #expect(editor.marked == "{\n\t|")
    }

    @Test func aReadOnlyEditorIgnoresCommands() {
        let editor = EditorHarness("a|\nb", language: "swift")
        defer { editor.close() }
        editor.controller.textView.isEditable = false
        editor.controller.toggleLineComment()
        editor.controller.moveLinesDown()
        editor.controller.duplicateLines()
        #expect(editor.text == "a\nb")
    }

    @Test func theSyntaxTreeStaysEqualToAFreshParse() throws {
        let editor = EditorHarness(CodeEditorTests.swiftSource, language: "swift")
        defer { editor.close() }
        editor.select([NSRange(location: 40, length: 60)])
        editor.controller.toggleLineComment()
        editor.controller.moveLinesDown()
        editor.controller.duplicateLines()
        editor.controller.insertTabOrIndent()
        editor.undo()
        editor.controller.insertIndentedNewline()
        let fresh = EditorHarness(language: "swift")
        defer { fresh.close() }
        fresh.controller.load(text: editor.text, languageID: "swift", highlighting: true)
        let incremental = try #require(editor.controller.syntaxTreeDescription)
        #expect(incremental == fresh.controller.syntaxTreeDescription)
    }

    @Test func aCommandFarBelowTheViewportScrollsItsLineIntoView() throws {
        let text = (1...400).map { "line \($0)" }.joined(separator: "\n")
        let editor = EditorHarness(text, language: "swift")
        defer { editor.close() }
        editor.controller.goTo(line: 300)
        for _ in 0..<60 { editor.controller.moveLinesDown() }
        let visible = try #require(editor.controller.textView.visibleTextRange)
        let cursor = try #require(editor.selections.first)
        #expect(visible.contains(cursor.location))
        #expect((editor.text as NSString).substring(with: NSRange(location: cursor.location, length: 8)) == "line 300")
    }
}

/// Key presses reach the commands only when the editor has keyboard focus.
@MainActor
@Suite struct EditorKeyTests {
    @Test func decodesTheShortcuts() {
        func decode(_ keyCode: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) -> EditorKey? {
            EditorKey.decode(keyCode: keyCode, characters: characters, modifiers: flags)
        }
        #expect(decode(Key.slash, "/", .command) == .toggleComment)
        // On layouts where the slash needs Shift.
        #expect(decode(26, "/", [.command, .shift]) == .toggleComment)
        #expect(decode(Key.slash, "?", [.command, .shift]) == nil)
        #expect(decode(Key.up, "", [.option, .numericPad, .function]) == .moveUp)
        #expect(decode(Key.down, "", .option) == .moveDown)
        #expect(decode(Key.up, "", []) == nil)
        #expect(decode(Key.up, "", [.option, .shift]) == nil)
        #expect(decode(Key.down, "", [.option, .shift]) == .duplicate)
        // ⇧⌘D belongs to the app (Delegate Task).
        #expect(decode(Key.d, "D", [.command, .shift]) == nil)
        #expect(decode(Key.d, "d", .command) == nil)
        #expect(decode(Key.returnKey, "\r", []) == .newline)
        #expect(decode(76, "\u{3}", .numericPad) == .newline)
        #expect(decode(Key.returnKey, "\r", .shift) == nil)
        #expect(decode(Key.returnKey, "\r", .command) == nil)
        #expect(decode(Key.tab, "\t", []) == .tab)
        #expect(decode(Key.tab, "\u{19}", .shift) == .backtab)
        #expect(decode(Key.tab, "\t", .control) == nil)
        #expect(decode(Key.f, "f", .command) == .find)
        #expect(decode(Key.f, "f", [.command, .option]) == .findAndReplace)
        #expect(decode(Key.g, "g", .command) == .findNext)
        #expect(decode(Key.g, "G", [.command, .shift]) == .findPrevious)
        #expect(decode(Key.escape, "\u{1B}", []) == .cancel)
        #expect(decode(Key.f, "f", [.command, .control]) == nil)
        #expect(decode(0, "a", .command) == nil)
        // A layout without Latin letters falls back to the key's position.
        #expect(decode(Key.f, "а", .command) == .find)
        #expect(decode(Key.g, "п", [.command, .shift]) == .findPrevious)
    }

    @Test func keysRunTheCommands() {
        let editor = EditorHarness("a\n  b|", language: "swift")
        defer { editor.close() }
        #expect(editor.press(Key.slash, "/", .command))
        #expect(editor.marked == "a\n  // b|")
        #expect(editor.press(Key.up, "", .option))
        #expect(editor.marked == "  // b|\na")
        #expect(editor.press(Key.down, "", .option))
        #expect(editor.press(Key.down, "", [.option, .shift]))
        #expect(editor.marked == "a\n  // b\n  // b|")
        #expect(editor.press(Key.returnKey, "\r"))
        #expect(editor.marked == "a\n  // b\n  // b\n  |")
        #expect(editor.press(Key.tab, "\t"))
        #expect(editor.marked == "a\n  // b\n  // b\n    |")
        #expect(editor.press(Key.tab, "\u{19}", .shift))
        #expect(editor.marked == "a\n  // b\n  // b\n|")
    }

    @Test func otherKeysAreLeftToTheTextView() {
        let editor = EditorHarness("a|", language: "swift")
        defer { editor.close() }
        #expect(!editor.press(0, "a"))
        #expect(!editor.press(Key.up, ""))
        #expect(!editor.press(Key.returnKey, "\r", .shift))
        #expect(!editor.press(Key.escape, "\u{1B}"))
        #expect(editor.marked == "a|")
    }

    @Test func keysAreIgnoredWithoutFocus() {
        let editor = EditorHarness("a|", language: "swift")
        defer { editor.close() }
        editor.window.makeFirstResponder(nil)
        #expect(!editor.press(Key.slash, "/", .command))
        #expect(!editor.press(Key.returnKey, "\r"))
        #expect(!editor.press(Key.f, "f", .command))
        #expect(editor.marked == "a|")
        #expect(!editor.controller.find.isVisible)
    }

    @Test func typingKeysAreLeftToTheInputMethodWhileItComposes() {
        let editor = EditorHarness("a|", language: "swift")
        defer { editor.close() }
        let textView = editor.controller.textView
        textView.setMarkedText(
            "´", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(textView.hasMarkedText())
        #expect(!editor.press(Key.returnKey, "\r"))
        #expect(!editor.press(Key.tab, "\t"))
        let text = editor.text
        editor.controller.toggleLineComment()
        editor.controller.duplicateLines()
        #expect(editor.text == text)
        textView.insertText("á", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!textView.hasMarkedText())
        #expect(editor.press(Key.returnKey, "\r"))
    }

    @Test func aReadOnlyEditorLeavesTypingKeysAlone() {
        let editor = EditorHarness("a|", language: "swift")
        defer { editor.close() }
        editor.controller.textView.isEditable = false
        #expect(!editor.press(Key.returnKey, "\r"))
        #expect(!editor.press(Key.tab, "\t"))
        #expect(editor.text == "a")
    }
}
