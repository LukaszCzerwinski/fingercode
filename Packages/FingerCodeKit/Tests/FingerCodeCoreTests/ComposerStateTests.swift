import Testing

@testable import FingerCodeCore

@MainActor
@Suite struct ComposerStateTests {
    @Test func sendingTrimsRemembersAndClears() {
        let composer = ComposerState()
        #expect(!composer.canSend)
        composer.draft = "  \n"
        #expect(composer.takeDraft() == nil)
        composer.draft = " first\nline two \n"
        #expect(composer.canSend)
        #expect(composer.takeDraft() == "first\nline two")
        #expect(composer.draft.isEmpty)
        composer.draft = "first\nline two"
        _ = composer.takeDraft()
        // The same prompt twice in a row is remembered once.
        #expect(composer.sent == ["first\nline two"])
    }

    @Test func arrowsStepThroughSentPromptsFromAnEmptyField() {
        let composer = ComposerState()
        #expect(!composer.recall(-1))
        for text in ["one", "two", "three"] {
            composer.draft = text
            _ = composer.takeDraft()
        }
        #expect(composer.recall(-1))
        #expect(composer.draft == "three")
        #expect(composer.recall(-1))
        #expect(composer.recall(-1))
        #expect(composer.draft == "one")
        // At the oldest the key is still used, so the cursor does not jump about.
        #expect(composer.recall(-1))
        #expect(composer.draft == "one")
        #expect(composer.recall(1))
        #expect(composer.draft == "two")
        #expect(composer.recall(1))
        #expect(composer.recall(1))
        #expect(composer.draft.isEmpty)
        // Down in an empty field is an ordinary key.
        #expect(!composer.recall(1))
    }

    @Test func arrowsAreLeftAloneWhileWriting() {
        let composer = ComposerState()
        composer.draft = "sent"
        _ = composer.takeDraft()
        composer.draft = "a draft"
        #expect(!composer.recall(-1))
        #expect(composer.draft == "a draft")
        // A recalled prompt that was then edited is a draft too.
        composer.draft = ""
        _ = composer.recall(-1)
        composer.draft += "!"
        #expect(!composer.recall(-1))
        #expect(!composer.recall(1))
    }

    @Test func aMentionIsTheTokenBeingTypedAtTheEnd() {
        let composer = ComposerState()
        composer.draft = "look at"
        #expect(composer.mentionQuery == nil)
        composer.draft = "look at @"
        #expect(composer.mentionQuery == "")
        composer.draft = "look at @src/Sha"
        #expect(composer.mentionQuery == "src/Sha")
        composer.draft = "mail me@example.com now"
        #expect(composer.mentionQuery == nil)
        composer.draft = "@a done\n"
        #expect(composer.mentionQuery == nil)
    }

    @Test func completingReplacesOnlyTheMention() {
        let composer = ComposerState()
        composer.draft = "compare @a.ts with\n@sha"
        composer.completeMention(with: "@src/Shape.swift")
        #expect(composer.draft == "compare @a.ts with\n@src/Shape.swift ")
        #expect(composer.mentionQuery == nil)
        composer.completeMention(with: "@x")
        #expect(composer.draft == "compare @a.ts with\n@src/Shape.swift ")
    }

    @Test func aReferenceIsTheHashTokenBeingTypedAtTheEnd() {
        let composer = ComposerState()
        composer.draft = "as decided in #"
        #expect(composer.referenceQuery == "")
        composer.draft = "as decided in #cache inval"
        #expect(composer.referenceQuery == nil)
        composer.draft = "as decided in #cache"
        #expect(composer.referenceQuery == "cache")
        // A Markdown heading being typed and a word with a hash inside are not references.
        composer.draft = "## Plan"
        #expect(composer.referenceQuery == nil)
        composer.draft = "##"
        #expect(composer.referenceQuery == nil)
        composer.draft = "C#"
        #expect(composer.referenceQuery == nil)
        #expect(composer.mentionQuery == nil)
    }

    @Test func completingAReferencePutsTheBlockOnItsOwnLines() {
        let composer = ComposerState()
        composer.draft = "Apply the same fix as #n+1"
        composer.completeReference(with: "Reference: …\n> quoted")
        #expect(composer.draft == "Apply the same fix as \nReference: …\n> quoted\n\n")
        composer.draft = "#"
        composer.completeReference(with: "Reference: …")
        #expect(composer.draft == "Reference: …\n\n")
        composer.completeReference(with: "ignored")
        #expect(composer.draft == "Reference: …\n\n")
    }

    @Test func filesAreReferencedFromTheProjectRootWhenThatIsSafe() {
        let root = "/work/demo"
        #expect(ComposerState.reference(to: "/work/demo/src/a.ts", projectRoot: root) == "@src/a.ts")
        #expect(ComposerState.reference(to: "/work/demo/my notes.md", projectRoot: root + "/") == "my notes.md")
        #expect(ComposerState.reference(to: "/tmp/shot.png", projectRoot: root) == "/tmp/shot.png")
        #expect(ComposerState.reference(to: "/work/demo-two/a.ts", projectRoot: root) == "/work/demo-two/a.ts")
    }

    @Test func droppedFilesGoAtTheEnd() {
        let composer = ComposerState()
        composer.append(references: [])
        #expect(composer.draft.isEmpty)
        composer.draft = "see"
        composer.append(references: ["@a.ts", "/tmp/b.png"])
        #expect(composer.draft == "see @a.ts /tmp/b.png ")
        composer.append(references: ["@c.ts"])
        #expect(composer.draft == "see @a.ts /tmp/b.png @c.ts ")
    }

    @Test func aQuoteLeavesRoomForTheQuestion() {
        let composer = ComposerState()
        composer.quote("")
        #expect(composer.draft.isEmpty)
        composer.draft = "About this"
        composer.quote("> one\n> two")
        #expect(composer.draft == "About this\n> one\n> two\n\n")
    }

    @Test func insertingPutsTextAtTheCaretWithSpaceAround() {
        let composer = ComposerState()
        composer.draft = "look at and fix"
        let caret = composer.insert("@a.png", replacing: 8..<8)
        #expect(composer.draft == "look at @a.png and fix")
        #expect(caret == 15)
        // Over a selection, and glued to nothing.
        composer.draft = "see THIS now"
        composer.insert("https://example.com", replacing: 4..<8)
        #expect(composer.draft == "see https://example.com now")
        composer.draft = "word"
        composer.insert("@b.png", replacing: 2..<2)
        #expect(composer.draft == "wo @b.png rd")
        // No caret known, or one past the end: the end.
        composer.draft = "end"
        #expect(composer.insert("@c.png") == 11)
        #expect(composer.draft == "end @c.png ")
        composer.insert("@d.png", replacing: 90..<99)
        #expect(composer.draft == "end @c.png @d.png ")
    }
}

@MainActor
@Suite struct ComposerReferenceTests {
    @Test func droppedThingsGoWhereTheCaretWasAndAreRemembered() {
        let composer = ComposerState()
        composer.draft = "look at this"
        composer.caret = 8..<8
        let caret = composer.add([.reference("/tmp/my shot.png"), .text("https://example.com")])
        #expect(composer.draft == "look at /tmp/my shot.png https://example.com this")
        #expect(caret == 45)
        #expect(composer.knownReferences == ["/tmp/my shot.png"])
        // No caret known: at the end.
        composer.caret = nil
        composer.add([.reference("@a.ts")])
        #expect(composer.draft.hasSuffix("this @a.ts "))
    }

    @Test func pastedTextGoesInAsItIs() {
        let composer = ComposerState()
        composer.draft = "ab"
        #expect(composer.insert("X\nY", replacing: 1..<1, spaced: false) == 4)
        #expect(composer.draft == "aX\nYb")
    }

    @Test func linesOfAFileAreNamedTheWayClaudeCodeWritesThem() {
        let root = "/work/demo"
        #expect(
            ComposerState.reference(to: "/work/demo/src/cart.ts", projectRoot: root, lines: 24...26)
                == "@src/cart.ts#L24-26")
        #expect(
            ComposerState.reference(to: "/work/demo/src/cart.ts", projectRoot: root, lines: 7...7) == "@src/cart.ts#L7")
        #expect(ComposerState.reference(to: "/work/demo/src/cart.ts", projectRoot: root, lines: nil) == "@src/cart.ts")
        // A plain path keeps the lines too; line 0 does not exist.
        #expect(ComposerState.reference(to: "/tmp/a b.ts", projectRoot: root, lines: 3...4) == "/tmp/a b.ts#L3-4")
        #expect(ComposerState.reference(to: "/work/demo/a.ts", projectRoot: root, lines: 0...2) == "@a.ts")
    }

    @Test func aMentionGoesWhereTheCaretIsAndTheNextOneAfterIt() {
        let composer = ComposerState()
        composer.draft = "use a Map here"
        composer.caret = 0..<0
        composer.mention("@src/cart.ts#L24-26")
        #expect(composer.draft == "@src/cart.ts#L24-26 use a Map here")
        #expect(composer.knownReferences.contains("@src/cart.ts#L24-26"))
        composer.mention("@src/tax.ts#L39")
        #expect(composer.draft == "@src/cart.ts#L24-26 @src/tax.ts#L39 use a Map here")
        // Into an empty prompt, ready for the rest of it.
        let empty = ComposerState()
        empty.mention("@a.ts")
        #expect(empty.draft == "@a.ts ")
        #expect(empty.mentionQuery == nil)
        empty.mention("")
        #expect(empty.draft == "@a.ts ")
    }

    @Test func nothingIsBeingTypedAfterAMarker() {
        let composer = ComposerState()
        composer.fieldChanged(to: "see @src/a.ts", endsWithReference: true)
        #expect(composer.mentionQuery == nil)
        composer.fieldChanged(to: "see @src/a.ts", endsWithReference: false)
        #expect(composer.mentionQuery == "src/a.ts")
        // A draft set from elsewhere is read as text until the field says otherwise.
        composer.fieldChanged(to: "see @src/a.ts", endsWithReference: true)
        composer.draft = "see @sr"
        #expect(composer.mentionQuery == "sr")
        composer.completeMention(with: "@src/a.ts")
        #expect(composer.knownReferences.contains("@src/a.ts"))
    }
}
