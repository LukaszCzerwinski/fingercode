import AppKit
import Testing

@testable import EditorKit

/// Runs one command on an editor and checks the result against `LineModel` or against what the command may
/// change at most.
@MainActor
private struct CommandCheck {
    let editor: EditorHarness
    let commentPrefix: String?
    let context: String
    let before: String
    let selections: [NSRange]
    let model: LineModel

    init(editor: EditorHarness, commentPrefix: String?, context: String) {
        self.editor = editor
        self.commentPrefix = commentPrefix
        self.context = context
        before = editor.text
        selections = editor.selections
        model = LineModel(before)
    }

    private var single: NSRange? { selections.count == 1 ? selections.first : nil }

    func run(_ command: Int) {
        switch command {
        case 0: toggleComment()
        case 1: move(up: true)
        case 2: move(up: false)
        case 3: duplicate()
        case 4: typeWhitespace(newline: true)
        case 5: typeWhitespace(newline: false)
        case 6: changeIndentation(indent: true)
        default: changeIndentation(indent: false)
        }
    }

    private func toggleComment() {
        editor.controller.toggleLineComment()
        guard let prefix = commentPrefix else {
            #expect(editor.text == before, "\(context): comment without a token")
            return
        }
        let after = LineModel(editor.text)
        #expect(after.lines.count == model.lines.count, "\(context): comment changed the line count")
        #expect(after.lines.map(\.terminator) == model.lines.map(\.terminator))
        for (old, new) in zip(model.contents, after.contents) where old != new {
            let (shorter, longer) = old.utf16.count < new.utf16.count ? (old, new) : (new, old)
            // The longer line is the shorter one with the token, or the token and a space, put in once.
            let candidates = [prefix + " ", prefix].compactMap { token -> String? in
                guard let range = longer.range(of: token) else { return nil }
                return longer.replacingCharacters(in: range, with: "")
            }
            #expect(candidates.contains(shorter), "\(context): \(old.debugDescription) became \(new.debugDescription)")
        }
    }

    private func move(up: Bool) {
        let controller = editor.controller
        if up { controller.moveLinesUp() } else { controller.moveLinesDown() }
        let after = LineModel(editor.text)
        #expect(after.contents.sorted() == model.contents.sorted(), "\(context): move lost or changed a line")
        #expect(after.lines.map(\.terminator).sorted() == model.lines.map(\.terminator).sorted())
        guard let single else { return }
        let expected = model.moved(model.touched(by: single), up: up) ?? model
        #expect(after == expected, "\(context): move")
        guard editor.text != before else { return }
        // Moving back restores the text exactly.
        if up { controller.moveLinesDown() } else { controller.moveLinesUp() }
        #expect(editor.text == before, "\(context): move there and back")
        #expect(editor.selections.first?.location == single.location, "\(context): cursor after move back")
        // A selection that ended just past the block's line break cannot keep that end while the block is the
        // last line, which has none; everything else comes back exactly.
        let last = single.length > 0 ? (before as NSString).character(at: single.upperBound - 1) : 0
        if last != 0x0A && last != 0x0D {
            #expect(editor.selections == selections, "\(context): selection after move there and back")
        }
    }

    private func duplicate() {
        editor.controller.duplicateLines()
        guard let single else {
            #expect(LineModel(editor.text).lines.count > model.lines.count, "\(context): nothing duplicated")
            return
        }
        let ending = model.lines[0].terminator.isEmpty ? "\n" : model.lines[0].terminator
        let expected = model.duplicated(model.touched(by: single), lineEnding: ending)
        #expect(editor.text == expected.text, "\(context): duplicate")
        #expect(editor.selections.first?.length == single.length, "\(context): selection after duplicate")
    }

    /// Return and Tab may only add whitespace, in place of the selected text.
    private func typeWhitespace(newline: Bool) {
        if newline { editor.controller.insertIndentedNewline() } else { editor.controller.insertTabOrIndent() }
        let spansLines = selections.contains {
            (before as NSString).substring(with: $0).contains(where: \.isNewline)
        }
        // Tab with a selection over several lines indents them and keeps the selected text.
        let kept = !newline && spansLines ? before : removing(selections, from: before)
        #expect(withoutWhitespace(editor.text) == withoutWhitespace(kept), "\(context): typed more than whitespace")
        if newline {
            #expect(LineModel(editor.text).lines.count > LineModel(kept).lines.count, "\(context): no new line")
        }
    }

    /// Indent and outdent may only change the whitespace at the start of lines.
    private func changeIndentation(indent: Bool) {
        if indent { editor.controller.indentLines() } else { editor.controller.outdentLines() }
        let after = LineModel(editor.text)
        #expect(after.lines.map(\.terminator) == model.lines.map(\.terminator), "\(context): line breaks changed")
        for (old, new) in zip(model.contents, after.contents) {
            let content = String(old.drop { $0 == " " || $0 == "\t" })
            #expect(new.hasSuffix(content), "\(context): indentation changed more than leading whitespace")
            #expect(indent ? new.count >= old.count : new.count <= old.count, "\(context): wrong direction")
        }
    }
}

@MainActor
@Suite struct EditorFuzzTests {
    @Test(arguments: [1, 2, 3, 4, 5, 6] as [UInt64])
    func randomCommandsMatchTheirModelsAndUndoExactly(seed: UInt64) throws {
        var generator = FuzzGenerator(state: seed)
        let languages: [String?] = ["swift", "python", "typescript", nil, "json", "markdown"]
        let language = languages[Int(seed) % languages.count]
        let editor = EditorHarness(Fuzz.text(&generator, pieces: 40), language: language)
        defer { editor.close() }
        editor.controller.indentStyle = seed.isMultiple(of: 2) ? .spaces(Int(seed) % 5 + 1) : .tab
        let undoManager = try #require(editor.controller.textView.undoManager)
        for step in 0..<250 {
            // Sometimes type something, so commands meet ordinary edits and their undo groups.
            if Int.random(in: 0..<5, using: &generator) == 0 {
                editor.select(Fuzz.selections(in: editor.text, &generator))
                editor.controller.textView.insertText(Fuzz.text(&generator, pieces: 3))
            }
            if (editor.text as NSString).length > 4000 {
                editor.controller.load(
                    text: Fuzz.text(&generator, pieces: 30), languageID: language, highlighting: true)
            }
            editor.select(Fuzz.selections(in: editor.text, &generator))
            let before = editor.marked
            let depth = undoManager.undoCount
            let command = Int.random(in: 0..<8, using: &generator)
            let context = "seed \(seed) step \(step) command \(command) on \(before.debugDescription)"
            CommandCheck(editor: editor, commentPrefix: Language.lineComment(forID: language), context: context)
                .run(command)
            Fuzz.checkSelections(of: editor, context)
            let after = editor.marked
            // Whatever the command did is undone in exactly as many steps as it added, to the exact state.
            let steps = undoManager.undoCount - depth
            guard steps > 0 else {
                #expect(editor.text == Marked(before).text, "\(context): text changed without an undo step")
                continue
            }
            // Two for a move that was moved back by the check.
            #expect(steps <= 2, "\(context): took \(steps) undo steps")
            for _ in 0..<steps { editor.undo() }
            #expect(editor.marked == before, "\(context): undo")
            if Bool.random(using: &generator) {
                for _ in 0..<steps { editor.redo() }
                #expect(editor.marked == after, "\(context): redo")
            }
            editor.controller.updateDecorations()
        }
        #expect(editor.controller.syntaxTreeDescription != nil || language == nil)
    }
}
