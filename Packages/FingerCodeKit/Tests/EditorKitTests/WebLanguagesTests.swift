import Foundation
import SwiftTreeSitter
import Testing

@testable import EditorKit

@MainActor
@Suite struct WebLanguagesTests {
    static let html = """
        <!DOCTYPE html>
        <html lang="en">
          <!-- note -->
          <body class="main"><p>Hi</p></body>
        </html>

        """

    static let css = """
        /* note */
        @media (min-width: 600px) {
          .card > a:hover { color: #fff; margin: 0 auto !important; }
        }
        :root { --gap: 4px; }

        """

    static let php = """
        <p>Before</p>
        <?php
        declare(strict_types=1);

        namespace App\\Models;

        #[Attribute(Attribute::TARGET_CLASS)]
        final class Route {}

        enum Suit: string
        {
            case Hearts = 'H';
            case Spades = 'S';

            public function label(): string
            {
                return match ($this) {
                    Suit::Hearts => 'Red',
                    Suit::Spades => 'Black',
                };
            }
        }

        final class User
        {
            public function __construct(
                public readonly int $id,
                private readonly string|null $name = null,
            ) {}
        }

        $user = new User(id: 1, name: 'Ada');
        echo Suit::Hearts->label();
        ?>
        <p>After</p>

        """

    /// The capture names of each piece of text the highlight query marks, and whether the parse had errors.
    private func captures(_ source: String, language id: String) throws -> (names: [String: Set<String>], error: Bool) {
        let grammar = try #require(Grammar.load(for: id))
        let parser = Parser()
        try parser.setLanguage(grammar.language)
        let tree = try #require(parser.parse(source))
        let root = try #require(tree.rootNode)
        let string = source as NSString
        let context = Predicate.Context(textProvider: { range, _ in string.substring(with: range) })
        var names: [String: Set<String>] = [:]
        for named in grammar.highlights.execute(node: root, in: tree).resolve(with: context).highlights() {
            names[string.substring(with: named.range), default: []].insert(named.name)
        }
        return (names, root.hasError)
    }

    @Test func webFilesAreRecognised() {
        func id(_ name: String) -> String { Language.detect(for: URL(fileURLWithPath: "/site/\(name)")).id }
        #expect(id("index.html") == "html")
        #expect(id("old.HTM") == "html")
        #expect(id("page.xhtml") == "html")
        #expect(id("site.css") == "css")
        #expect(id("index.php") == "php")
        #expect(id("view.phtml") == "php")
        #expect(SnippetHighlighter.languageID(forFence: "htm") == "html")
        #expect(SnippetHighlighter.languageID(forFence: "php") == "php")
    }

    @Test func htmlMarksTagsAttributesAndComments() throws {
        let (names, error) = try captures(Self.html, language: "html")
        #expect(!error)
        #expect(names["html"]?.contains("tag") == true)
        #expect(names["body"]?.contains("tag") == true)
        #expect(names["lang"]?.contains("attribute") == true)
        #expect(names["en"]?.contains("string") == true)
        #expect(names["<!-- note -->"]?.contains("comment") == true)
    }

    @Test func cssMarksPropertiesSelectorsAndAtRules() throws {
        let (names, error) = try captures(Self.css, language: "css")
        #expect(!error)
        #expect(names["color"]?.contains("property") == true)
        #expect(names["margin"]?.contains("property") == true)
        #expect(names["a"]?.contains("tag") == true)
        #expect(names["hover"]?.contains("attribute") == true)
        #expect(names["@media"]?.contains("keyword") == true)
        #expect(names["600px"]?.contains("number") == true)
        #expect(names["px"]?.contains("type") == true)
        #expect(names["/* note */"]?.contains("comment") == true)
    }

    @Test func php8SyntaxParsesAndIsMarked() throws {
        let (names, error) = try captures(Self.php, language: "php")
        #expect(!error)
        #expect(names["<?php"]?.contains("tag") == true)
        for keyword in ["enum", "match", "readonly", "final", "namespace"] {
            #expect(names[keyword]?.contains("keyword") == true, "\(keyword)")
        }
        #expect(names["__construct"]?.contains("constructor") == true)
        #expect(names["User"]?.contains("constructor") == true)
        #expect(names["string"]?.contains("type.builtin") == true)
        #expect(names["label"]?.contains("function.method") == true)
        #expect(names["'Red'"]?.contains("string") == true)
    }

    /// Every capture the new grammars produce gets a colour, except plain variables, which keep the text colour.
    @Test(arguments: ["html", "css", "php"])
    func everyCaptureHasAColour(id: String) throws {
        let source = ["html": Self.html, "css": Self.css, "php": Self.php][id] ?? ""
        let colors = EditorTheme(variant: .dark).captureColors()
        let names = try captures(source, language: id).names.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        #expect(!names.isEmpty)
        for name in names where name != "variable" {
            #expect(colors.color(for: name) != nil, "\(name)")
        }
    }
}
