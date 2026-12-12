import AppKit
import Testing

@testable import EditorKit

/// Showing, hiding, focus and highlights of find, with a plain AppKit stand-in for the app's find bar.
@MainActor
@Suite struct FindBarTests {
    private func makeBar() -> (bar: NSView, query: NSTextField, replace: NSTextField) {
        let query = NSTextField(frame: NSRect(x: 0, y: 24, width: 200, height: 22))
        let replace = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 22))
        let bar = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 46))
        bar.addSubview(query)
        bar.addSubview(replace)
        bar.widthAnchor.constraint(equalToConstant: 200).isActive = true
        bar.heightAnchor.constraint(equalToConstant: 46).isActive = true
        return (bar, query, replace)
    }

    private func isFocused(_ field: NSTextField, in window: NSWindow) -> Bool {
        (window.firstResponder as? NSView)?.isDescendant(of: field) == true
    }

    @Test func commandFShowsTheBarAndEscapeReturnsToTheText() {
        let editor = EditorHarness("one |two", language: nil)
        defer { editor.close() }
        let (bar, query, _) = makeBar()
        editor.controller.installFindBar(bar)
        #expect(bar.isHidden)
        #expect(editor.press(Key.f, "f", .command))
        let find = editor.controller.find
        #expect(find.isVisible)
        #expect(!find.showsReplace)
        #expect(!bar.isHidden)
        #expect(isFocused(query, in: editor.window))
        // The bar sits in the editor's top-right corner.
        editor.window.layoutIfNeeded()
        #expect(bar.frame.maxX <= editor.controller.view.bounds.maxX - 8)
        #expect(bar.frame.minX > editor.controller.view.bounds.midX)
        // Escape, pressed in the field, closes and puts the cursor back in the text.
        #expect(editor.press(Key.escape, "\u{1B}"))
        #expect(!find.isVisible)
        #expect(bar.isHidden)
        #expect(editor.controller.isFocused)
        #expect(editor.marked == "one |two")
        // With the bar closed, Escape is not ours.
        #expect(!editor.press(Key.escape, "\u{1B}"))
    }

    @Test func optionCommandFShowsReplaceAndCommandFKeepsIt() {
        let editor = EditorHarness("|a", language: nil)
        defer { editor.close() }
        editor.controller.installFindBar(makeBar().bar)
        let find = editor.controller.find
        let before = find.focusRequest
        #expect(editor.press(Key.f, "f", [.command, .option]))
        #expect(find.isVisible && find.showsReplace)
        #expect(find.focusRequest == before + 1)
        // ⌘F from inside the bar keeps the replace row.
        #expect(editor.press(Key.f, "f", .command))
        #expect(find.showsReplace)
        find.close()
        editor.controller.showFind()
        #expect(find.isVisible && !find.showsReplace)
        editor.controller.showFindAndReplace()
        #expect(find.showsReplace)
    }

    @Test func aSelectionInOneLineBecomesTheQuery() {
        let editor = EditorHarness("«foo» bar foo\nbaz", language: nil)
        defer { editor.close() }
        editor.controller.installFindBar(makeBar().bar)
        let find = editor.controller.find
        editor.press(Key.f, "f", .command)
        #expect(find.query == "foo")
        #expect(find.state.matchCount == 2)
        #expect(find.state.currentIndex == 0)
        find.close()
        // A selection across lines does not.
        editor.select([NSRange(location: 10, length: 6)])
        editor.press(Key.f, "f", .command)
        #expect(find.query == "foo")
    }

    @Test func nextAndPreviousKeysWorkFromTheTextAndFromTheBar() {
        let editor = EditorHarness("|ab ab ab", language: nil)
        defer { editor.close() }
        editor.controller.installFindBar(makeBar().bar)
        let find = editor.controller.find
        find.setQuery("ab")
        // From the text, with the bar closed.
        #expect(editor.press(Key.g, "g", .command))
        #expect(find.state.currentIndex == 1)
        #expect(editor.press(Key.g, "G", [.command, .shift]))
        #expect(find.state.currentIndex == 0)
        // From the bar's field.
        editor.press(Key.f, "f", .command)
        #expect(!editor.controller.isFocused)
        #expect(editor.press(Key.g, "g", .command))
        #expect(editor.press(Key.g, "g", .command))
        #expect(editor.marked == "ab ab «ab»")
        // Editing keys are not ours while the bar has focus.
        #expect(!editor.press(Key.returnKey, "\r"))
        #expect(!editor.press(Key.tab, "\t"))
        #expect(!editor.press(Key.slash, "/", .command))
        #expect(editor.text == "ab ab ab")
        // The menu actions.
        editor.controller.findNext()
        #expect(find.state.currentIndex == 0)
        editor.controller.findPrevious()
        #expect(find.state.currentIndex == 2)
    }

    @Test func escapeInTheTextClosesTheBarToo() {
        let editor = EditorHarness("|a", language: nil)
        defer { editor.close() }
        editor.controller.installFindBar(makeBar().bar)
        editor.controller.showFind()
        editor.controller.focus()
        #expect(editor.press(Key.escape, "\u{1B}"))
        #expect(!editor.controller.find.isVisible)
    }

    @Test func findWorksWithoutABarInstalled() {
        let editor = EditorHarness("|ab ab", language: nil)
        defer { editor.close() }
        editor.controller.showFind()
        editor.controller.find.setQuery("ab")
        editor.controller.findNext()
        #expect(editor.marked == "ab «ab»")
        editor.controller.find.close()
        #expect(editor.controller.isFocused)
    }

    @Test func installingANewBarReplacesTheOldOne() {
        let editor = EditorHarness("|a", language: nil)
        defer { editor.close() }
        let first = makeBar().bar
        let second = makeBar().bar
        editor.controller.installFindBar(first)
        editor.controller.showFind()
        editor.controller.installFindBar(second)
        #expect(first.superview == nil)
        #expect(second.superview === editor.controller.view)
        #expect(!second.isHidden)
    }

    @Test func visibleMatchesAreHighlightedWhileTheBarIsOpen() throws {
        let lines = (1...500).map { "match \($0)" }.joined(separator: "\n")
        let editor = EditorHarness("|" + lines, language: nil)
        defer { editor.close() }
        let controller = editor.controller
        let decorations = try #require(controller.decorations)
        controller.find.setQuery("match")
        controller.updateDecorations()
        // Nothing is drawn until the bar is shown.
        #expect(decorations.content.matches.isEmpty)
        controller.showFind()
        controller.updateDecorations()
        let visible = try #require(controller.textView.visibleTextRange)
        #expect(decorations.content.currentMatch == NSRange(location: 0, length: 5))
        #expect(!decorations.content.matches.isEmpty)
        #expect(decorations.content.matches.count < 200)
        #expect(decorations.content.matches.allSatisfy { $0.intersection(visible) != nil })
        #expect(!decorations.content.matches.contains(NSRange(location: 0, length: 5)))
        // Editing updates the highlights; closing removes them.
        controller.focus()
        editor.select([NSRange(location: 0, length: 5)])
        controller.textView.insertText("x")
        controller.updateDecorations()
        #expect(decorations.content.currentMatch == nil)
        #expect(decorations.content.matches.first == NSRange(location: 4, length: 5))
        controller.find.close()
        controller.updateDecorations()
        #expect(decorations.content == EditorDecorations.Content())
    }

    @Test func highlightsFollowScrolling() throws {
        let lines = (1...2000).map { "match \($0)" }.joined(separator: "\n")
        let editor = EditorHarness("|" + lines, language: nil)
        defer { editor.close() }
        let controller = editor.controller
        controller.showFind()
        controller.find.setQuery("match 1500")
        controller.updateDecorations()
        let decorations = try #require(controller.decorations)
        let current = try #require(decorations.content.currentMatch)
        let visible = try #require(controller.textView.visibleTextRange)
        #expect(visible.intersection(current) != nil)
        #expect((editor.text as NSString).substring(with: current) == "match 1500")
        controller.goTo(line: 1)
        controller.updateDecorations()
        #expect(decorations.content.currentMatch == nil)
    }
}
