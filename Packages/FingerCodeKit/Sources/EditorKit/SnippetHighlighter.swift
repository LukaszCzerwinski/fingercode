import AppKit
import SwiftTreeSitter

/// Syntax colours for a piece of code outside the editor, such as a code block in a conversation.
/// Parses once with the same grammars and colours the editor uses.
@MainActor
public enum SnippetHighlighter {
    public struct Span: Equatable {
        public let range: NSRange
        public let color: NSColor
        public let isComment: Bool
    }

    /// Longer snippets are left plain: a one-off parse of a huge block is not worth the wait.
    public static let maximumLength = 200_000

    private static let aliases: [String: String] = [
        "ts": "typescript", "js": "javascript", "mjs": "javascript", "cjs": "javascript", "py": "python",
        "python3": "python", "jsonc": "json", "jsonl": "json", "json5": "json", "md": "markdown",
        "htm": "html", "xhtml": "html", "yml": "yaml", "sh": "bash", "shell": "bash", "zsh": "bash",
        "kt": "kotlin", "kts": "kotlin", "plist": "xml", "htaccess": "apacheconf", "apache": "apacheconf",
        "env": "dotenv", "gitignore": "ignore", "patch": "diff", "editorconfig": "ini",
    ]

    /// The language id for the name written after a code fence, when there is a grammar or line syntax for it.
    public static func languageID(forFence name: String?) -> String? {
        guard let name = name?.lowercased().split(separator: " ").first.map(String.init) else { return nil }
        let id = aliases[name] ?? name
        return Grammar.supportedLanguageIDs.contains(id) || LineSyntax(languageID: id) != nil ? id : nil
    }

    /// Coloured ranges of `text` (UTF-16 offsets), in the order to apply them. Empty when the language
    /// has no grammar.
    public static func spans(in text: String, fence: String?, variant: EditorTheme.Variant) -> [Span] {
        guard text.utf16.count <= maximumLength, let id = languageID(forFence: fence) else { return [] }
        if let syntax = LineSyntax(languageID: id) { return lineSpans(in: text, syntax: syntax, variant: variant) }
        guard let grammar = Grammar.load(for: id) else { return [] }
        let parser = Parser()
        guard (try? parser.setLanguage(grammar.language)) != nil, let tree = parser.parse(text),
            let root = tree.rootNode
        else { return [] }
        let string = text as NSString
        let cursor = grammar.highlights.execute(node: root, in: tree)
        let context = Predicate.Context(textProvider: { range, _ in
            NSMaxRange(range) <= string.length ? string.substring(with: range) : nil
        })
        let colors = EditorTheme(variant: variant).captureColors()
        let whole = NSRange(location: 0, length: string.length)
        var named = cursor.resolve(with: context).highlights().map { ($0.name, $0.range) }
        // CSS and JavaScript in an HTML block, HTML in a PHP block: their colours come after the host's.
        let embedded = EmbeddedSyntax()
        embedded.rebuild(host: tree, grammar: grammar, text: string)
        for pass in embedded.passes(in: whole, context: context) { named += pass.highlights }
        return named.compactMap { name, range in
            guard let color = colors.color(for: name), let range = range.intersection(whole), range.length > 0
            else { return nil }
            return Span(range: range, color: color, isComment: name.hasPrefix("comment"))
        }
    }

    private static func lineSpans(in text: String, syntax: LineSyntax, variant: EditorTheme.Variant) -> [Span] {
        let colors = EditorTheme(variant: variant).captureColors()
        let string = text as NSString
        var spans: [Span] = []
        string.enumerateSubstrings(
            in: NSRange(location: 0, length: string.length), options: [.byLines, .substringNotRequired]
        ) { _, lineRange, _, _ in
            let line = string.substring(with: lineRange) as NSString
            for token in syntax.tokens(in: line) {
                guard let color = colors.color(for: token.name) else { continue }
                spans.append(
                    Span(
                        range: NSRange(location: lineRange.location + token.range.location, length: token.range.length),
                        color: color, isComment: token.name == "comment"))
            }
        }
        return spans
    }
}
