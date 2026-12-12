import AppKit
import Testing

@testable import EditorKit

@Suite struct TextSearchTests {
    private func find(_ query: String, in text: String, _ options: FindOptions = FindOptions()) throws -> [NSRange] {
        let regex = try TextSearch.compile(query, options: options)
        return TextSearch.matches(of: regex, in: text as NSString, limit: 1000, budget: 5).ranges
    }

    @Test func literalSearchIgnoresCaseByDefault() throws {
        #expect(try find("ab", in: "ab AB aB xab") == [0, 3, 6, 10].map { NSRange(location: $0, length: 2) })
        #expect(try find("ab", in: "ab AB", FindOptions(isCaseSensitive: true)) == [NSRange(location: 0, length: 2)])
        #expect(try find("zz", in: "ab").isEmpty)
        #expect(try find("a", in: "").isEmpty)
    }

    @Test func literalSearchTreatsRegexCharactersAsText() throws {
        #expect(try find("a.b(", in: "a.b( axb(") == [NSRange(location: 0, length: 4)])
        #expect(try find("[", in: "a[0]") == [NSRange(location: 1, length: 1)])
        #expect(try find("\\d", in: "1 \\d") == [NSRange(location: 2, length: 2)])
    }

    @Test func wholeWord() throws {
        let options = FindOptions(isWholeWord: true)
        #expect(
            try find("cat", in: "cat concat cat_ (cat)", options) == [0, 17].map { NSRange(location: $0, length: 3) })
        let regex = FindOptions(isRegex: true, isWholeWord: true)
        #expect(try find("a|b", in: "a ab b", regex) == [0, 5].map { NSRange(location: $0, length: 1) })
    }

    @Test func regexSearch() throws {
        let options = FindOptions(isRegex: true)
        #expect(
            try find("\\d+", in: "a1 b22 c", options) == [
                NSRange(location: 1, length: 1), NSRange(location: 4, length: 2),
            ])
        // ^ and $ work per line.
        #expect(try find("^b$", in: "a\nb\nc", options) == [NSRange(location: 2, length: 1)])
        // Patterns that match nothing at all positions give no matches rather than empty ones.
        #expect(try find("^", in: "a\nb", options).isEmpty)
        #expect(try find("x*", in: "axxb", options) == [NSRange(location: 1, length: 2)])
    }

    @Test(arguments: ["(", "[a-", "a{2,1}", "*", "(?<n", "\\"])
    func invalidRegexThrowsInsteadOfCrashing(pattern: String) {
        #expect(throws: (any Error).self) { try TextSearch.compile(pattern, options: FindOptions(isRegex: true)) }
        // The same text is a fine literal query.
        #expect(throws: Never.self) { try TextSearch.compile(pattern, options: FindOptions()) }
    }

    @Test func composedCharactersAndCrlf() throws {
        let text = "é👩‍💻é\r\n👩‍💻"
        #expect(try find("👩‍💻", in: text) == [NSRange(location: 1, length: 5), NSRange(location: 9, length: 5)])
        #expect(try find("é\r\n", in: text) == [NSRange(location: 6, length: 3)])
    }

    @Test func stopsAtTheLimit() throws {
        let regex = try TextSearch.compile("a", options: FindOptions())
        let outcome = TextSearch.matches(
            of: regex, in: String(repeating: "a", count: 50) as NSString, limit: 10, budget: 5)
        #expect(outcome.ranges.count == 10)
        #expect(outcome.isTruncated)
        #expect(!outcome.timedOut)
    }

    @Test func aRunawayPatternIsCutShort() throws {
        let regex = try TextSearch.compile("(a+)+$", options: FindOptions(isRegex: true))
        let text = String(repeating: "a", count: 40) + "b\n"
        let clock = ContinuousClock()
        var outcome = TextSearch.Outcome()
        let elapsed = clock.measure {
            outcome = TextSearch.matches(of: regex, in: text as NSString, limit: 1000, budget: 0.1)
        }
        #expect(outcome.timedOut)
        #expect(elapsed < .seconds(3))
        #expect(
            TextSearch.replacements(of: regex, in: text as NSString, template: "", isRegex: true, budget: 0.1) == nil)
    }

    @Test func replacementTemplates() throws {
        let text = "key=value" as NSString
        let regex = try TextSearch.compile("(\\w+)=(\\w+)", options: FindOptions(isRegex: true))
        let match = NSRange(location: 0, length: 9)
        func replace(_ template: String, isRegex: Bool = true) -> String {
            TextSearch.replacement(for: match, of: regex, in: text, template: template, isRegex: isRegex)
        }
        #expect(replace("$2=$1") == "value=key")
        #expect(replace("$2=$1", isRegex: false) == "$2=$1")
        #expect(replace("$0!") == "key=value!")
        #expect(replace("\\$1") == "$1")
        // Odd templates must not crash, whatever they produce.
        for template in ["$", "$9", "\\", "$$", "${x}", "$1$", "\\\\", "$10", ""] { _ = replace(template) }
        // A range that is not a match of the pattern is replaced literally.
        #expect(
            TextSearch.replacement(
                for: NSRange(location: 0, length: 2), of: regex, in: text, template: "$1", isRegex: true) == "$1")
        #expect(
            TextSearch.replacement(
                for: NSRange(location: 5, length: 50), of: regex, in: text, template: "x", isRegex: true) == "x")
    }
}

@MainActor
@Suite struct FindSessionTests {
    @Test func settingTheQueryCountsAndSelectsTheFirstMatchFromTheCursor() {
        let editor = EditorHarness("foo bar\n|foo Foo\nfoo", language: "swift")
        defer { editor.close() }
        let find = editor.controller.find
        find.setQuery("foo")
        #expect(find.state == FindSession.State(matchCount: 4, currentIndex: 1, isTruncated: false, message: nil))
        #expect(editor.marked == "foo bar\n«foo» Foo\nfoo")
        // Typing more of the query keeps searching from the same place.
        find.setQuery("foo f")
        #expect(find.state.matchCount == 1)
        #expect(editor.marked == "foo bar\n«foo F»oo\nfoo")
        find.setQuery("nothing")
        #expect(find.state == FindSession.State())
        #expect(editor.marked == "foo bar\n«foo F»oo\nfoo")
        find.setQuery("")
        #expect(find.state == FindSession.State())
    }

    @Test func optionsChangeTheMatches() {
        let editor = EditorHarness("|cat Cat concat c.t", language: nil)
        defer { editor.close() }
        let find = editor.controller.find
        find.setQuery("cat")
        #expect(find.state.matchCount == 3)
        find.setOptions(FindOptions(isCaseSensitive: true))
        #expect(find.state.matchCount == 2)
        find.setOptions(FindOptions(isCaseSensitive: true, isWholeWord: true))
        #expect(find.state.matchCount == 1)
        find.setOptions(FindOptions(isRegex: true))
        find.setQuery("c.t")
        #expect(find.state.matchCount == 4)
        find.setOptions(FindOptions())
        #expect(find.state.matchCount == 1)
    }

    @Test func anInvalidRegexShowsAMessageAndRecovers() {
        let editor = EditorHarness("|a(b", language: nil)
        defer { editor.close() }
        let find = editor.controller.find
        find.setOptions(FindOptions(isRegex: true))
        find.setQuery("a(")
        #expect(find.state.message == "Invalid regular expression")
        #expect(find.state.matchCount == 0)
        find.findNext()
        find.findPrevious()
        find.replaceCurrent()
        #expect(find.replaceAll() == 0)
        #expect(editor.marked == "|a(b")
        find.setQuery("a\\(")
        #expect(find.state.message == nil)
        #expect(find.state.matchCount == 1)
    }

    @Test func nextAndPreviousWrapAround() {
        let editor = EditorHarness("|ab ab ab", language: nil)
        defer { editor.close() }
        let find = editor.controller.find
        find.setQuery("ab")
        #expect(find.state.currentIndex == 0)
        find.findNext()
        find.findNext()
        #expect(editor.marked == "ab ab «ab»")
        #expect(find.state.currentIndex == 2)
        find.findNext()
        #expect(find.state.currentIndex == 0)
        find.findPrevious()
        #expect(find.state.currentIndex == 2)
        find.findPrevious()
        #expect(editor.marked == "ab «ab» ab")
        // From a cursor between matches.
        editor.select([NSRange(location: 2, length: 0)])
        #expect(find.state.currentIndex == nil)
        find.findPrevious()
        #expect(find.state.currentIndex == 0)
        editor.select([NSRange(location: 2, length: 0)])
        find.findNext()
        #expect(find.state.currentIndex == 1)
    }

    @Test func theCurrentMatchFollowsTheSelectionAndTheText() {
        let editor = EditorHarness("|ab ab", language: nil)
        defer { editor.close() }
        let find = editor.controller.find
        find.setQuery("ab")
        editor.select([NSRange(location: 3, length: 2)])
        #expect(find.state.currentIndex == 1)
        editor.select([NSRange(location: 3, length: 1)])
        #expect(find.state.currentIndex == nil)
        // An edit elsewhere is picked up the next time the session is asked.
        editor.select([NSRange(location: 5, length: 0)])
        editor.controller.textView.insertText(" ab")
        find.findNext()
        #expect(find.state.matchCount == 3)
        #expect(find.state.currentIndex == 0)
    }

    @Test func replaceCurrentReplacesThenMovesOn() throws {
        let editor = EditorHarness("|a1 a2 a3", language: nil)
        defer { editor.close() }
        let find = editor.controller.find
        find.setQuery("a")
        find.replacement = "aa"
        editor.select([NSRange(location: 0, length: 0)])
        // The selection is not on a match yet: the first press only shows what would be replaced.
        find.replaceCurrent()
        #expect(editor.marked == "«a»1 a2 a3")
        find.replaceCurrent()
        #expect(editor.marked == "aa1 «a»2 a3")
        #expect(find.state.matchCount == 4)
        find.replaceCurrent()
        find.replaceCurrent()
        #expect(editor.text == "aa1 aa2 aa3")
        let undoManager = try #require(editor.controller.textView.undoManager)
        #expect(undoManager.undoCount == 3)
        editor.undo()
        #expect(editor.marked == "aa1 aa2 «a»3")
    }

    @Test func regexReplaceUsesCaptureGroups() {
        let editor = EditorHarness("|x=1, y=22", language: nil)
        defer { editor.close() }
        let find = editor.controller.find
        find.setOptions(FindOptions(isRegex: true))
        find.setQuery("(\\w)=(\\d+)")
        find.replacement = "$2:$1"
        find.replaceCurrent()
        #expect(editor.text == "1:x, y=22")
        #expect(find.replaceAll() == 1)
        #expect(editor.text == "1:x, 22:y")
    }

    @Test func replaceAllIsOneUndoStep() throws {
        let source = "foo\r\nFoo 👩‍💻 foo\nbar foo|"
        let editor = EditorHarness(source, language: "swift")
        defer { editor.close() }
        let find = editor.controller.find
        find.setQuery("foo")
        let before = editor.marked
        var changes = 0
        editor.controller.onTextChange = { _ in changes += 1 }
        find.replacement = "quux"
        #expect(find.replaceAll() == 4)
        #expect(editor.text == "quux\r\nquux 👩‍💻 quux\nbar quux")
        #expect(changes == 1)
        #expect(find.state.matchCount == 0)
        let undoManager = try #require(editor.controller.textView.undoManager)
        #expect(undoManager.undoCount == 1)
        editor.undo()
        #expect(editor.marked == before)
        editor.redo()
        #expect(editor.text == "quux\r\nquux 👩‍💻 quux\nbar quux")
        // Replacing with nothing, and with text that contains the query.
        find.setQuery("quux")
        find.replacement = "quuxquux"
        #expect(find.replaceAll() == 4)
        find.replacement = ""
        #expect(find.replaceAll() == 8)
        #expect(editor.text == "\r\n 👩‍💻 \nbar ")
    }

    @Test func replaceAllWithNothingToDo() {
        let editor = EditorHarness("|abc", language: nil)
        defer { editor.close() }
        let find = editor.controller.find
        #expect(find.replaceAll() == 0)
        find.setQuery("zzz")
        #expect(find.replaceAll() == 0)
        let empty = EditorHarness("", language: nil)
        defer { empty.close() }
        empty.controller.find.setQuery("a")
        #expect(empty.controller.find.replaceAll() == 0)
        empty.controller.find.findNext()
        empty.controller.find.replaceCurrent()
        #expect(empty.text.isEmpty)
        #expect(editor.controller.textView.undoManager?.canUndo == false)
    }

    @Test func matchesBeyondTheLimitAreReportedAsTruncated() {
        let editor = EditorHarness("|" + String(repeating: "a ", count: FindSession.matchLimit + 5), language: nil)
        defer { editor.close() }
        let find = editor.controller.find
        find.setQuery("a")
        #expect(find.state.matchCount == FindSession.matchLimit)
        #expect(find.state.isTruncated)
        // Replace All is not limited by the count shown.
        find.replacement = "b"
        #expect(find.replaceAll() == FindSession.matchLimit + 5)
        #expect(!editor.text.contains("a"))
    }
}
