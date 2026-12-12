import AppKit
import Testing

@testable import EditorKit

@MainActor
@Suite struct EmbeddedLanguagesTests {
    static let html = """
        <!DOCTYPE html>
        <html>
          <head>
            <style>
              section > .card { margin: 0 auto; }
            </style>
          </head>
          <body class="main">
            <p>Hi</p>
            <script>
              const answer = 42;
            </script>
          </body>
        </html>

        """

    static let php = """
        <div class="box">Before</div>
        <?php echo 'inside'; ?>
        <style>footer { padding: 1px; }</style>
        <script>let count = <?= $total ?>;</script>
        <span>After</span>

        """

    private let colors = EditorTheme(variant: .dark).captureColors()

    private func color(_ editor: EditorHarness, of word: String, after anchor: String = "") -> NSColor? {
        let text = editor.text as NSString
        let start = anchor.isEmpty ? 0 : NSMaxRange(text.range(of: anchor))
        let range = text.range(of: word, range: NSRange(location: start, length: text.length - start))
        guard range.location != NSNotFound else { return nil }
        let storage: NSTextStorage = editor.controller.textView.textStorage
        return storage.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
    }

    private func layers(_ editor: EditorHarness) -> [String] {
        editor.controller.highlighter?.embeddedLayers.map(\.id) ?? []
    }

    /// Every colour run of the text, to compare an edited editor with a freshly loaded one.
    private func colourRuns(_ editor: EditorHarness) -> [String] {
        let storage: NSTextStorage = editor.controller.textView.textStorage
        var runs: [String] = []
        let whole = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(.foregroundColor, in: whole) { value, range, _ in
            runs.append("\(range.location)+\(range.length) \((value as? NSColor)?.description ?? "none")")
        }
        return runs
    }

    private func freshRuns(_ text: String, language: String) -> [String] {
        let fresh = EditorHarness(text, language: language)
        defer { fresh.close() }
        return colourRuns(fresh)
    }

    @Test func styleBlockGetsCSSColours() {
        let editor = EditorHarness(Self.html, language: "html")
        defer { editor.close() }
        #expect(color(editor, of: "margin") == colors.color(for: "property"))
        #expect(color(editor, of: "card") == colors.color(for: "property"))
        #expect(color(editor, of: "section", after: "<style>") == colors.color(for: "tag"))
        #expect(color(editor, of: "auto") == EditorTheme(variant: .dark).text)
        // The host's own colours stay outside the block.
        #expect(color(editor, of: "body") == colors.color(for: "tag"))
        #expect(color(editor, of: "class") == colors.color(for: "attribute"))
    }

    @Test func scriptBlockGetsJavaScriptColours() {
        let editor = EditorHarness(Self.html, language: "html")
        defer { editor.close() }
        #expect(color(editor, of: "const") == colors.color(for: "keyword"))
        #expect(color(editor, of: "42") == colors.color(for: "number"))
        #expect(layers(editor) == ["css", "javascript"])
    }

    @Test func phpFileColoursItsHTMLAndKeepsPHPColoursInside() {
        let editor = EditorHarness(Self.php, language: "php")
        defer { editor.close() }
        #expect(color(editor, of: "div") == colors.color(for: "tag"))
        #expect(color(editor, of: "span") == colors.color(for: "tag"))
        #expect(color(editor, of: "class") == colors.color(for: "attribute"))
        #expect(color(editor, of: "echo") == colors.color(for: "keyword"))
        #expect(color(editor, of: "'inside'") == colors.color(for: "string"))
        #expect(color(editor, of: "<?=") == colors.color(for: "tag"))
        // HTML inside PHP brings its own embedded code: CSS in `<style>`, JavaScript around a `<?= ?>` tag.
        #expect(color(editor, of: "padding") == colors.color(for: "property"))
        #expect(color(editor, of: "let") == colors.color(for: "keyword"))
        #expect(layers(editor) == ["html", "css", "javascript"])
        let script = editor.controller.highlighter?.embeddedLayers.last?.ranges ?? []
        #expect(script.count == 2, "the PHP tag is cut out of the script")
    }

    @Test func editInsideStyleBlockRecolours() {
        let source = "<style>\n  .card {  }\n</style>\n<p>Hi</p>\n"
        let editor = EditorHarness(source, language: "html")
        defer { editor.close() }
        let inside = (source as NSString).range(of: "{ ").upperBound
        editor.controller.textView.replaceCharacters(in: NSRange(location: inside, length: 0), with: "color: red;")
        #expect(color(editor, of: "color") == colors.color(for: "property"))
        // Typing a new block into a file that had none gives it CSS colours too.
        let end = editor.controller.textView.textStorage.length
        editor.controller.textView.replaceCharacters(
            in: NSRange(location: end, length: 0), with: "<style>main { gap: 2px; }</style>\n")
        #expect(color(editor, of: "gap") == colors.color(for: "property"))
        #expect(layers(editor) == ["css", "css"])
        #expect(colourRuns(editor) == freshRuns(editor.text, language: "html"))
    }

    @Test func deletingTheClosingTagEndsTheBlock() {
        let editor = EditorHarness("<style>a { top: 0; }</style>\n<p>b { left: 0; }</p>\n", language: "html")
        defer { editor.close() }
        #expect(color(editor, of: "left") == EditorTheme(variant: .dark).text)
        let close = (editor.text as NSString).range(of: "</style>")
        editor.controller.textView.replaceCharacters(in: close, with: "")
        // Without `</style>` the rest of the file is CSS.
        #expect(color(editor, of: "left") == colors.color(for: "property"))
        #expect(colourRuns(editor) == freshRuns(editor.text, language: "html"))
    }

    @Test func htmlWithoutEmbeddedCodeIsUnaffected() {
        let editor = EditorHarness("<body class=\"main\"><p>Hi { color: red; }</p></body>\n", language: "html")
        defer { editor.close() }
        #expect(layers(editor).isEmpty)
        #expect(color(editor, of: "body") == colors.color(for: "tag"))
        #expect(color(editor, of: "color") == EditorTheme(variant: .dark).text)
    }

    @Test(arguments: ["<style>\n.card { color: red;", "<script>\nconst x = `open", "<?php echo 1; ?><style>p {"])
    func unterminatedBlockDoesNotCrash(source: String) {
        let editor = EditorHarness(source, language: source.hasPrefix("<?php") ? "php" : "html")
        defer { editor.close() }
        #expect(!layers(editor).isEmpty)
        for piece in ["}", "\n", "</style>", "<"] {
            let end = editor.controller.textView.textStorage.length
            editor.controller.textView.replaceCharacters(in: NSRange(location: end, length: 0), with: piece)
        }
        editor.controller.textView.replaceCharacters(in: NSRange(location: 0, length: 7), with: "")
        #expect(editor.controller.highlighter?.treeDescription != nil)
    }

    /// Random edits around block boundaries must leave the same colours as loading the result afresh.
    @Test(arguments: ["html", "php"])
    func randomEditsMatchAFreshLoad(language: String) {
        let source = language == "php" ? Self.php : Self.html
        let editor = EditorHarness(source, language: language)
        defer { editor.close() }
        var generator = FuzzGenerator(state: 7)
        let pieces = [
            "<style>", "</style>", "<script>", "</script>", "<?php ", " ?>", "{", "}", "a: b;", "\n", " ", "",
        ]
        for _ in 0..<150 {
            let storage: NSTextStorage = editor.controller.textView.textStorage
            let location = Int.random(in: 0...storage.length, using: &generator)
            let length = Int.random(in: 0...min(6, storage.length - location), using: &generator)
            let piece = pieces.randomElement(using: &generator) ?? ""
            editor.controller.textView.replaceCharacters(in: NSRange(location: location, length: length), with: piece)
        }
        let fresh = EditorHarness(editor.text, language: language)
        defer { fresh.close() }
        let edited = editor.controller.highlighter?.embeddedLayers.map { "\($0.id) \($0.ranges)" }
        #expect(edited == fresh.controller.highlighter?.embeddedLayers.map { "\($0.id) \($0.ranges)" })
        #expect(colourRuns(editor) == colourRuns(fresh))
    }

    @Test func snippetsColourEmbeddedCode() throws {
        let text = "<style>p { color: red; }</style>"
        let spans = SnippetHighlighter.spans(in: text, fence: "html", variant: .dark)
        let property = try #require(spans.last { (text as NSString).substring(with: $0.range) == "color" })
        #expect(property.color == colors.color(for: "property"))
    }
}
