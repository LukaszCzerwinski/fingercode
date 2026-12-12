import AppKit
import Testing

@testable import EditorKit

/// A deterministic generator, so a failing fuzz run can be reproduced.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

@MainActor
@Suite struct CodeEditorTests {
    static let swiftSource = """
        import Foundation

        /// A shape.
        struct Circle {
            let radius: Double
            func area() -> Double {
                return .pi * radius * radius  // πr²
            }
        }

        """

    /// Hosts the editor in an off-screen window so layout and the visible range are real.
    private func makeEditor(_ text: String, language: String?) -> (CodeEditorController, NSWindow) {
        let controller = CodeEditorController(theme: EditorTheme(variant: .dark))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.layoutIfNeeded()
        controller.load(text: text, languageID: language, highlighting: true)
        return (controller, window)
    }

    @Test(arguments: [
        "swift", "typescript", "tsx", "javascript", "jsx", "python", "json", "markdown", "html", "css", "php",
    ])
    func everyGrammarLoadsWithItsHighlightQuery(id: String) {
        #expect(Grammar.load(for: id) != nil)
    }

    /// The app loads a file into an editor that still has its starting size and only then gives it its
    /// place in the window. The lines that come into view that way used to stay without colours.
    @Test func linesThatComeIntoViewWhenTheEditorGrowsAreColoured() throws {
        let controller = CodeEditorController(theme: EditorTheme(variant: .dark))
        controller.loadViewIfNeeded()
        let source = (1...200).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        controller.load(text: source, languageID: "swift", highlighting: true)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 1400), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 800, height: 1400))
        window.layoutIfNeeded()

        let storage = try #require(controller.textView.textStorage)
        let text = storage.string as NSString
        let visible = try #require(controller.textView.visibleTextRange)
        let line = text.range(of: "let value45 ")
        #expect(visible.contains(line.location))
        func color(at offset: Int) -> NSColor? {
            storage.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor
        }
        #expect(color(at: line.location) != nil)
        #expect(color(at: line.location) == color(at: 0))
        #expect(color(at: line.location) != color(at: line.location + 4))
    }

    @Test func bundledFontIsUsed() {
        #expect(EditorFont.regular(size: 14).fontName == "JetBrainsMonoNL-Regular")
    }

    @Test func keywordsAndCommentsAreColoured() throws {
        let (controller, window) = makeEditor(Self.swiftSource, language: "swift")
        defer { window.close() }
        let storage = try #require(controller.textView.textStorage)
        let text = storage.string as NSString
        func color(of word: String) -> NSColor? {
            storage.attribute(.foregroundColor, at: text.range(of: word).location, effectiveRange: nil) as? NSColor
        }
        let plain = color(of: "radius")
        #expect(color(of: "struct") != nil)
        #expect(color(of: "struct") != plain)
        #expect(color(of: "/// A shape") != color(of: "struct"))
    }

    @Test func typingValidCodeKeepsTheTreeEqualToAFreshParse() throws {
        let (controller, window) = makeEditor("", language: "swift")
        defer { window.close() }
        for character in Self.swiftSource {
            let end = controller.textView.textStorage.length
            controller.textView.replaceCharacters(in: NSRange(location: end, length: 0), with: String(character))
        }
        #expect(controller.text == Self.swiftSource)
        let incremental = try #require(controller.syntaxTreeDescription)
        let (fresh, freshWindow) = makeEditor(Self.swiftSource, language: "swift")
        defer { freshWindow.close() }
        #expect(incremental == fresh.syntaxTreeDescription)
    }

    @Test(arguments: ["swift", "typescript", "python", "json", "markdown"])
    func randomEditsNeverCorruptTheText(language: String) {
        let (controller, window) = makeEditor(Self.swiftSource, language: language)
        defer { window.close() }
        var generator = SeededGenerator(state: 42)
        var model = Self.swiftSource as NSString
        let pieces = [
            "a", " ", "\n", "{", "}", "(", "\"", "/*", "//", "let x = 1\n", "é", "👩‍💻", "\t", "func f() {}\n", "",
        ]
        var changes = 0
        controller.onTextChange = { _ in changes += 1 }
        for _ in 0..<600 {
            let location = Int.random(in: 0...model.length, using: &generator)
            let length = Int.random(in: 0...min(12, model.length - location), using: &generator)
            // Never split a surrogate pair or a composed character: the text view would not either.
            let range = model.rangeOfComposedCharacterSequences(for: NSRange(location: location, length: length))
            let piece = pieces.randomElement(using: &generator) ?? ""
            model = model.replacingCharacters(in: range, with: piece) as NSString
            controller.textView.replaceCharacters(in: range, with: piece)
            #expect(controller.text == model as String)
        }
        #expect(changes > 0)
        #expect(controller.syntaxTreeDescription != nil)
    }

    @Test func replacingTextFromOutsideKeepsTheCursorAndDoesNotReportAUserEdit() {
        let (controller, window) = makeEditor(Self.swiftSource, language: "swift")
        defer { window.close() }
        var reported = false
        controller.onTextChange = { _ in reported = true }
        controller.goTo(line: 5, column: 9)
        let before = controller.textView.selectionManager.textSelections.first?.range
        controller.replaceText(Self.swiftSource + "// appended\n")
        #expect(controller.text.hasSuffix("// appended\n"))
        #expect(controller.textView.selectionManager.textSelections.first?.range == before)
        #expect(!reported)
    }

    @Test func goToClampsToTheDocument() {
        let (controller, window) = makeEditor("one\ntwo\nthree", language: nil)
        defer { window.close() }
        var cursor: CodeEditorController.Cursor?
        controller.onCursorChange = { cursor = $0 }
        controller.goTo(line: 2, column: 3)
        #expect(cursor?.line == 2)
        #expect(cursor?.column == 3)
        controller.goTo(line: 2, column: 99)
        #expect(cursor?.column == 4)
        controller.goTo(line: 999)
        #expect(cursor?.line == 3)
    }

    @Test func largeDocumentLoadsQuickly() {
        let text = String(repeating: "let value = compute(1, \"two\")  // comment\n", count: 60_000)
        let clock = ContinuousClock()
        var window: NSWindow?
        let elapsed = clock.measure {
            let (_, made) = makeEditor(text, language: "swift")
            window = made
        }
        window?.close()
        // A hosted CI runner is a small virtual machine: it gets more time than a developer's Mac.
        let limit: Duration = ProcessInfo.processInfo.environment["CI"] == nil ? .seconds(3) : .seconds(10)
        #expect(elapsed < limit, "loading took \(elapsed)")
    }
}
