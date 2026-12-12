import AppKit
import Testing

@testable import EditorKit

@MainActor
@Suite struct FindFuzzTests {
    private static let queries = [
        "a", "bc", " ", "\n", "(", "//", "é", "👩‍💻", "x = 1", "foo", "{", "\r\n", "", "aa", "[", "\\", "$1", ".*",
    ]

    /// What a literal, case-sensitive search must find and what replacing all of it must give, computed by
    /// Foundation. Code unit by code unit, like the editor: "é" does not match "e" plus a combining accent.
    private func literal(_ query: String, replacedBy replacement: String, in text: String) -> (count: Int, text: String)
    {
        guard !query.isEmpty else { return (0, text) }
        let string = text as NSString
        let whole = NSRange(location: 0, length: string.length)
        let marked = string.replacingOccurrences(of: query, with: "\u{1}", options: .literal, range: whole)
        return (
            marked.unicodeScalars.filter { $0 == "\u{1}" }.count,
            string.replacingOccurrences(of: query, with: replacement, options: .literal, range: whole)
        )
    }

    @Test(arguments: [11, 12, 13] as [UInt64])
    func randomFindAndReplaceMatchesFoundationsLiteralSearch(seed: UInt64) {
        var generator = FuzzGenerator(state: seed)
        let editor = EditorHarness(Fuzz.text(&generator, pieces: 60), language: "swift")
        defer { editor.close() }
        let find = editor.controller.find
        find.show()
        for step in 0..<200 {
            if (editor.text as NSString).length > 6000 || editor.text.isEmpty {
                editor.controller.load(text: Fuzz.text(&generator, pieces: 60), languageID: "swift", highlighting: true)
            }
            let query = Self.queries.randomElement(using: &generator) ?? ""
            let isRegex = Int.random(in: 0..<6, using: &generator) == 0
            find.setOptions(FindOptions(isRegex: isRegex, isCaseSensitive: true, isWholeWord: false))
            find.setQuery(query)
            find.replacement = Self.queries.randomElement(using: &generator) ?? ""
            find.refresh()
            let before = editor.text
            let context = "seed \(seed) step \(step) query \(query.debugDescription) in \(before.debugDescription)"
            let expected = literal(query, replacedBy: find.replacement, in: before)
            if !isRegex { #expect(find.state.matchCount == expected.count, "\(context): count") }
            switch Int.random(in: 0..<6, using: &generator) {
            case 0: find.findNext()
            case 1: find.findPrevious()
            case 2: find.replaceCurrent()
            case 3:
                let replaced = find.replaceAll()
                if !isRegex {
                    #expect(replaced == expected.count, "\(context): replace all count")
                    #expect(editor.text == expected.text, "\(context): replace all")
                }
                if replaced > 0 {
                    editor.undo()
                    #expect(editor.text == before, "\(context): undo of replace all")
                    if Bool.random(using: &generator) { editor.redo() }
                }
            case 4:
                editor.select(Fuzz.selections(in: editor.text, &generator))
                editor.controller.textView.insertText(Fuzz.text(&generator, pieces: 2))
            default:
                find.close()
                find.show(replace: Bool.random(using: &generator))
            }
            Fuzz.checkSelections(of: editor, context)
            if let index = find.state.currentIndex {
                #expect(index >= 0 && index < find.state.matchCount, "\(context): current index out of range")
            }
            editor.controller.updateDecorations()
        }
    }

    @Test func randomKeyPressesNeverCrash() {
        var generator = FuzzGenerator(state: 99)
        // Old Mac line endings and selections that split a CRLF pair or an emoji: nothing a user can easily
        // produce, but nothing may crash on it either.
        let editor = EditorHarness(Fuzz.text(&generator, pieces: 50) + "\ra\r\rb\r\n", language: "typescript")
        defer { editor.close() }
        let keys: [(UInt16, String, NSEvent.ModifierFlags)] = [
            (Key.slash, "/", .command), (Key.up, "", .option), (Key.down, "", .option),
            (Key.down, "", [.option, .shift]), (Key.returnKey, "\r", []), (Key.tab, "\t", []),
            (Key.tab, "\u{19}", .shift), (Key.f, "f", .command), (Key.f, "f", [.command, .option]),
            (Key.g, "g", .command), (Key.g, "G", [.command, .shift]), (Key.escape, "\u{1B}", []),
        ]
        let typed = ["\r", "x", "\n", "(", "é"]
        for _ in 0..<600 {
            if Int.random(in: 0..<4, using: &generator) == 0 {
                editor.select(Fuzz.selections(in: editor.text, &generator, anywhere: true))
            }
            switch Int.random(in: 0..<14, using: &generator) {
            case 0: editor.undo()
            case 1: editor.redo()
            case 2: editor.controller.find.setQuery(Fuzz.pieces.randomElement(using: &generator) ?? "")
            case 3: editor.controller.focus()
            case 4: editor.controller.textView.insertText(typed.randomElement(using: &generator) ?? "")
            case 5: editor.controller.find.replaceAll()
            default:
                let key = keys.randomElement(using: &generator) ?? keys[0]
                editor.press(key.0, key.1, key.2)
            }
            Fuzz.checkSelections(of: editor, "key fuzz")
            editor.controller.updateDecorations()
        }
    }
}
