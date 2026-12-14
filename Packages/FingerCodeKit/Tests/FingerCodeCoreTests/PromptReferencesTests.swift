import Testing

@testable import FingerCodeCore

@Suite struct PromptReferencesTests {
    private let files: Set<String> = ["/p/src/a.ts", "/p/README.md", "/tmp/shot.png", "/Users/me/My Shots/one two.png"]
    private let folders: Set<String> = ["/p/src", "/tmp"]

    private func kind(_ path: String) -> PromptReferences.Kind? {
        files.contains(path) ? .file : (folders.contains(path) ? .folder : nil)
    }

    private func segments(_ text: String, known: Set<String> = []) -> [PromptReferences.Segment] {
        PromptReferences.segments(in: text, projectRoot: "/p", known: known, kind: kind)
    }

    @Test func mentionsAndPathsThatExistAreFiles() {
        #expect(
            segments("look at @src/a.ts and /tmp/shot.png please") == [
                .text("look at "), .reference(text: "@src/a.ts", path: "/p/src/a.ts"), .text(" and "),
                .reference(text: "/tmp/shot.png", path: "/tmp/shot.png"), .text(" please"),
            ])
        // A folder can be mentioned, but a bare folder path in prose stays prose.
        #expect(segments("@src in /tmp") == [.reference(text: "@src", path: "/p/src"), .text(" in /tmp")])
    }

    @Test func linesOfAFileAreAPartOfItsReference() {
        #expect(
            segments("@src/a.ts#L24-26 use a Map") == [
                .reference(text: "@src/a.ts#L24-26", path: "/p/src/a.ts"), .text(" use a Map"),
            ])
        #expect(
            segments("see /tmp/shot.png#L3") == [
                .text("see "), .reference(text: "/tmp/shot.png#L3", path: "/tmp/shot.png"),
            ])
        // Only a suffix of digits names lines; anything else is part of the name.
        #expect(segments("@src/a.ts#L2-x") == [.text("@src/a.ts#L2-x")])
        #expect(segments("@src/a.ts#Lx") == [.text("@src/a.ts#Lx")])
        #expect(PromptReferences.lines(of: "@src/a.ts#L24-26") == 24...26)
        #expect(PromptReferences.lines(of: "@src/a.ts#L9") == 9...9)
        #expect(PromptReferences.lines(of: "@src/a.ts") == nil)
        #expect(PromptReferences.lines(of: "@src/a.ts#L26-24") == nil)
        #expect(PromptReferences.lines(of: "@src/a.ts#L0") == nil)
        #expect(PromptReferences.lines(of: "#L5") == nil)
        #expect(PromptReferences.path(of: "@src/a.ts#L1-2", projectRoot: "/p") == "/p/src/a.ts")
        #expect(PromptReferences.path(of: "/tmp/x#L1", projectRoot: "/p") == "/tmp/x")
        #expect(PromptReferences.lineSuffix(4...4) == "#L4" && PromptReferences.lineSuffix(4...9) == "#L4-9")
    }

    @Test func whatIsNotThereStaysText() {
        let prose = "mail me@src/a.ts or @nope.ts, @README.md."
        #expect(segments(prose) == [.text(prose)])
        #expect(segments("@") == [.text("@")])
        #expect(segments("") == [])
    }

    @Test func knownReferencesMayHoldSpaces() {
        let shot = "/Users/me/My Shots/one two.png"
        #expect(
            segments("see \(shot) here", known: [shot]) == [
                .text("see "), .reference(text: shot, path: shot), .text(" here"),
            ])
        // Only as a whole word.
        #expect(segments("see \(shot)x", known: [shot]) == [.text("see \(shot)x")])
        // A relative one counts from the project.
        #expect(
            segments("docs/my notes.md", known: ["docs/my notes.md"]) == [
                .reference(text: "docs/my notes.md", path: "/p/docs/my notes.md")
            ])
        // The longer of two that begin alike.
        #expect(
            segments("/a b c", known: ["/a b", "/a b c"]) == [.reference(text: "/a b c", path: "/a b c")])
    }

    @Test func aChangeIsOneReplacementOfWholeWords() throws {
        // A mention completed at the end: the whole word is replaced, so it can be shown as a file.
        let completed = try #require(PromptReferences.change(from: "fix @sr", to: "fix @src/a.ts "))
        #expect(completed.range == 4..<7 && completed.caret == 14)
        #expect(completed.replacement(in: "fix @src/a.ts ", oldLength: 7) == "@src/a.ts ")
        // Something put in the middle of a word: the caret goes after it, not after the word.
        let inside = try #require(PromptReferences.change(from: "hello world", to: "hello worXXld"))
        #expect(inside.range == 6..<11 && inside.caret == 11)
        #expect(inside.replacement(in: "hello worXXld", oldLength: 11) == "worXXld")
        // Cleared after sending.
        let cleared = try #require(PromptReferences.change(from: "all of it", to: ""))
        #expect(cleared.range == 0..<9 && cleared.caret == 0)
        #expect(cleared.replacement(in: "", oldLength: 9).isEmpty)
        // A piece taken out between words.
        let removed = try #require(PromptReferences.change(from: "a @x.ts b", to: "a b"))
        #expect(removed.replacement(in: "a b", oldLength: 9).isEmpty || removed.range.count >= 6)
        #expect(PromptReferences.change(from: "same", to: "same") == nil)
    }

    @Test func aChangeAppliedGivesTheNewText() throws {
        let pairs = [
            ("", "one"), ("one two", "one three two"), ("a b c", "a c"), ("x", "y"), ("tail", "tail more"),
            ("a  b", "a b"), ("zażółć", "zażółć gęślą"), ("😀 a", "😀 b a"),
        ]
        for (old, new) in pairs {
            let change = try #require(PromptReferences.change(from: old, to: new))
            var units = Array(old.utf16)
            units.replaceSubrange(change.range, with: Array(change.replacement(in: new, oldLength: units.count).utf16))
            #expect(String(decoding: units, as: UTF16.self) == new)
            #expect(change.caret >= 0 && change.caret <= new.utf16.count)
        }
    }
}
