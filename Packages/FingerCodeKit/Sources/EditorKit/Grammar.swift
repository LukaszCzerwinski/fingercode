import Foundation
import SwiftTreeSitter
import TreeSitterBash
import TreeSitterCSS
import TreeSitterHTML
import TreeSitterJSON
import TreeSitterJava
import TreeSitterJavaScript
import TreeSitterKotlin
import TreeSitterMarkdown
import TreeSitterPHP
import TreeSitterPython
import TreeSitterSwift
import TreeSitterTSX
import TreeSitterTypeScript
import TreeSitterXML
import TreeSitterYAML

/// A tree-sitter grammar with its highlight query. Adding a language is one SPM dependency plus one case here.
struct Grammar {
    let language: SwiftTreeSitter.Language
    let highlights: Query
    /// Where code in another language sits in this grammar's tree; nil when it never does.
    var injections: Injections?

    /// Each capture of `query` is named after the language id of the code it marks. Regions of a `combined`
    /// language are parsed as one document, as PHP's HTML is: an element may open before a `<?php` tag and
    /// close after it. Other regions get a tree each, so an unclosed brace in one `<style>` stays there.
    struct Injections {
        let query: Query
        let combined: Set<String>
    }

    enum LoadError: Error { case queriesMissing(String) }

    /// Languages coloured with the grammar of another: markup built on HTML (single-file components and
    /// templates, whose `<script>` and `<style>` keep their colours), CSS dialects, XML vocabularies.
    /// Their own syntax on top (`{#if}`, `{{ }}`, `$variables`) stays in the text colour.
    static let borrowedGrammars: [String: String] = [
        "vue": "html", "svelte": "html", "astro": "html", "handlebars": "html", "ejs": "html",
        "nunjucks": "html", "twig": "html", "liquid": "html",
        "scss": "css", "less": "css",
        "svg": "xml", "plist": "xml",
        "mdx": "markdown",
    ]

    /// Language ids (see `Language.all`) that have a grammar of their own.
    private static let ownGrammars: Set<String> = [
        "swift", "typescript", "tsx", "javascript", "jsx", "python", "json", "markdown", "html", "css", "php",
        "xml", "yaml", "bash", "java", "kotlin",
    ]

    /// Language ids (see `Language.all`) that are coloured by a grammar, theirs or a borrowed one.
    static let supportedLanguageIDs: Set<String> = ownGrammars.union(borrowedGrammars.keys)

    @MainActor private static var cache: [String: Grammar] = [:]

    /// The grammar for a language id, or nil when the language has none (or its queries fail to load).
    @MainActor static func load(for languageID: String) -> Grammar? {
        let key = borrowedGrammars[languageID] ?? languageID
        if let cached = cache[key] { return cached }
        guard let grammar = try? make(key) else { return nil }
        cache[key] = grammar
        return grammar
    }

    private static func make(_ id: String) throws -> Grammar? {
        let javascript = "TreeSitterJavaScript_TreeSitterJavaScript"
        switch id {
        case "swift": return try make(tree_sitter_swift(), bundles: ["TreeSitterSwift_TreeSitterSwift"])
        case "javascript", "jsx": return try make(tree_sitter_javascript(), bundles: [javascript])
        case "typescript":
            // TypeScript's highlights.scm holds only its additions; it builds on JavaScript's,
            // minus the JSX node types the plain TypeScript grammar does not have.
            return try make(
                tree_sitter_typescript(), bundles: [javascript, "TreeSitterTypeScript_TreeSitterTypeScript"],
                dropJSX: true)
        case "tsx": return try make(tree_sitter_tsx(), bundles: [javascript, "TreeSitterTypeScript_TreeSitterTSX"])
        case "python": return try make(tree_sitter_python(), bundles: ["TreeSitterPython_TreeSitterPython"])
        case "json": return try make(tree_sitter_json(), bundles: ["TreeSitterJSON_TreeSitterJSON"])
        case "markdown": return try make(tree_sitter_markdown(), bundles: ["TreeSitterMarkdown_TreeSitterMarkdown"])
        case "html":
            return try make(
                tree_sitter_html(), bundles: ["TreeSitterHTML_TreeSitterHTML"],
                injections: htmlInjections)
        case "css": return try make(tree_sitter_css(), bundles: ["TreeSitterCSS_TreeSitterCSS"])
        // The grammar for whole files, HTML around `<?php` tags; `php_only` is for embedded code without tags.
        case "php":
            return try make(
                tree_sitter_php(), bundles: ["TreeSitterPHP_TreeSitterPHP"], injections: "(text) @html",
                combined: ["html"])
        default: return try makeConfigurationOrJVM(id)
        }
    }

    /// Grammars added for configuration files, scripts and Android: XML, YAML, shell, Java and Kotlin.
    private static func makeConfigurationOrJVM(_ id: String) throws -> Grammar? {
        switch id {
        // Its package copies `queries/xml` as a folder of that name.
        case "xml": return try make(tree_sitter_xml(), bundles: ["TreeSitterXML_TreeSitterXML"], queriesFolder: "xml")
        case "yaml": return try make(tree_sitter_yaml(), bundles: ["TreeSitterYAML_TreeSitterYAML"])
        case "bash": return try make(tree_sitter_bash(), bundles: ["TreeSitterBash_TreeSitterBash"])
        case "java": return try make(tree_sitter_java(), bundles: ["TreeSitterJava_TreeSitterJava"])
        case "kotlin": return try make(tree_sitter_kotlin(), bundles: ["TreeSitterKotlin_TreeSitterKotlin"])
        default: return nil
        }
    }

    /// `<style>` and `<script>` contents; a script marked `lang="ts"`, as in a Vue or Svelte component, is
    /// TypeScript. An element whose closing tag is not typed yet parses as an error
    /// node; its text still counts.
    private static let htmlInjections = """
        (style_element (raw_text) @css)
        (script_element (start_tag) @_tag (raw_text) @javascript (#not-match? @_tag "lang=[\\"']?ts"))
        (script_element (start_tag) @_tag (raw_text) @typescript (#match? @_tag "lang=[\\"']?ts"))
        (ERROR (start_tag (tag_name) @_tag) . (raw_text) @css (#match? @_tag "^[Ss][Tt][Yy][Ll][Ee]$"))
        (ERROR (start_tag (tag_name) @_tag) . (raw_text) @javascript (#match? @_tag "^[Ss][Cc][Rr][Ii][Pp][Tt]$"))
        """

    private static func make(
        _ pointer: OpaquePointer, bundles: [String], queriesFolder: String = "queries", dropJSX: Bool = false,
        injections: String? = nil, combined: Set<String> = []
    ) throws -> Grammar {
        let language = SwiftTreeSitter.Language(pointer)
        var source = ""
        for bundle in bundles {
            guard let url = queriesURL(bundle: bundle, folder: queriesFolder)?.appendingPathComponent("highlights.scm"),
                var text = try? String(contentsOf: url, encoding: .utf8)
            else { throw LoadError.queriesMissing(bundle) }
            if dropJSX {
                text = text.split(separator: "\n", omittingEmptySubsequences: false)
                    .filter { !$0.contains("jsx_") }
                    .joined(separator: "\n")
            }
            source += text + "\n"
        }
        var grammar = Grammar(language: language, highlights: try Query(language: language, data: Data(source.utf8)))
        if let injections {
            let query = try Query(language: language, data: Data(injections.utf8))
            grammar.injections = Injections(query: query, combined: combined)
        }
        return grammar
    }

    /// SwiftPM puts each grammar's `queries` folder into `<Package>_<Target>.bundle`: in Contents/Resources
    /// of the app, or beside the test bundle under `swift test`.
    private static func queriesURL(bundle name: String, folder: String) -> URL? {
        var bases = [
            Bundle.main.resourceURL, Bundle.main.bundleURL, Bundle.main.executableURL?.deletingLastPathComponent(),
        ]
        // This module's own resource bundle sits beside the grammars' bundles, wherever that is.
        bases.append(Bundle.module.bundleURL.deletingLastPathComponent())
        bases += Bundle.allBundles.map { $0.bundleURL.deletingLastPathComponent() }
        for base in bases.compactMap({ $0 }) {
            let bundleURL = base.appendingPathComponent("\(name).bundle")
            for sub in ["Contents/Resources/\(folder)", folder] {
                let url = bundleURL.appendingPathComponent(sub)
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }
}
