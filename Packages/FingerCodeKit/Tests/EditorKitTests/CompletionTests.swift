import AppKit
import Testing

@testable import EditorKit

@MainActor
@Suite struct CompletionTests {
    private let items = [
        EditorCompletion(label: "area()", detail: "Double", insertText: "area()"),
        EditorCompletion(label: "name", detail: nil, insertText: "name"),
        EditorCompletion(label: "surfaceArea", detail: nil, insertText: "surfaceArea"),
    ]

    @Test func whatStartsWithTheTypedTextComesFirst() {
        #expect(CodeEditorController.matching(items, prefix: "ar").map(\.label) == ["area()", "surfaceArea"])
        #expect(CodeEditorController.matching(items, prefix: "").count == 3)
        #expect(CodeEditorController.matching(items, prefix: "zzz").isEmpty)
    }

    @Test func theNearestNameComesFirst() {
        let names = ["RADIXCHAR", "radvisory", "radius", "parade"].map {
            EditorCompletion(label: $0, detail: nil, insertText: $0)
        }
        #expect(
            CompletionOffer.matching(names, prefix: "rad").map(\.label)
                == ["radius", "radvisory", "RADIXCHAR", "parade"])
    }

    @Test func anOfferNarrowsAndGoesRound() throws {
        #expect(CompletionOffer(all: items, start: 0, prefix: "zzz") == nil)
        var offer = try #require(CompletionOffer(all: items, start: 4, prefix: ""))
        offer.move(by: -1)
        #expect(offer.chosen.label == "surfaceArea")
        offer.move(by: 1)
        #expect(offer.chosen.label == "area()")
        offer.move(by: 1)
        let stillSome = offer.retype("ar")
        #expect(stillSome && offer.shown.count == 2 && offer.selected == 0)
        let none = offer.retype("arx")
        #expect(!none)
    }

    @Test func askingUnaskedWaitsForTwoLettersOrADot() {
        #expect(!CompletionOffer.isWorthAsking(prefix: "a", characterBefore: " "))
        #expect(CompletionOffer.isWorthAsking(prefix: "ar", characterBefore: " "))
        #expect(CompletionOffer.isWorthAsking(prefix: "", characterBefore: "."))
        #expect(!CompletionOffer.isWorthAsking(prefix: "", characterBefore: " "))
        #expect(!CompletionOffer.isWorthAsking(prefix: "12", characterBefore: " "))
    }

    @Test func typingNarrowsTheListAndReturnWritesThePick() {
        let editor = EditorHarness("shape.|\n")
        defer { editor.close() }
        editor.controller.showCompletions(items, automatic: true)
        #expect(editor.controller.isOfferingCompletions)
        #expect(editor.controller.completionPanel?.isVisible == true)

        editor.controller.textView.insertText("a")
        #expect(editor.controller.completionOffer?.shown.map(\.label) == ["area()", "name", "surfaceArea"])
        editor.controller.textView.insertText("r")
        #expect(editor.controller.completionOffer?.shown.map(\.label) == ["area()", "surfaceArea"])
        #expect(editor.press(Key.down))
        #expect(editor.press(Key.returnKey))
        #expect(editor.marked == "shape.surfaceArea|\n")
        #expect(!editor.controller.isOfferingCompletions)
        #expect(editor.controller.completionPanel?.isVisible == false)
        editor.undo()
        #expect(editor.text == "shape.ar\n")
    }

    @Test func escAndMovingAwayCloseTheList() {
        let editor = EditorHarness("let x = na|\nnext\n")
        defer { editor.close() }
        editor.controller.showCompletions(items)
        #expect(editor.controller.completionOffer?.chosen.label == "name")
        #expect(editor.press(Key.escape))
        #expect(!editor.controller.isOfferingCompletions)
        #expect(editor.marked == "let x = na|\nnext\n")

        editor.controller.showCompletions(items)
        editor.select([NSRange(location: 0, length: 0)])
        #expect(!editor.controller.isOfferingCompletions)

        editor.select([NSRange(location: 10, length: 0)])
        editor.controller.showCompletions(items)
        editor.controller.textView.insertText("z")
        #expect(!editor.controller.isOfferingCompletions)
        // With no list open the keys are the editor's own again.
        #expect(!editor.press(Key.down))
    }

    @Test func anUnaskedOfferStaysQuietWhenItHasNothingToAdd() {
        let editor = EditorHarness("let x = n|\n")
        defer { editor.close() }
        editor.controller.showCompletions(items, automatic: true)
        #expect(!editor.controller.isOfferingCompletions)
        editor.controller.textView.insertText("ame")
        editor.controller.showCompletions([items[1]], automatic: true)
        #expect(!editor.controller.isOfferingCompletions)
    }

    @Test func typingAsksForCompletionsOnce() async throws {
        let editor = EditorHarness("|\n")
        defer { editor.close() }
        var asked = 0
        editor.controller.onCompletionWanted = { asked += 1 }
        editor.controller.textView.insertText("a")
        editor.controller.textView.insertText("r")
        editor.controller.textView.insertText("e")
        try await Task.sleep(for: .milliseconds(400))
        #expect(asked == 1)
        editor.controller.textView.insertText(" pasted words")
        try await Task.sleep(for: .milliseconds(300))
        #expect(asked == 1)
    }
}
