import Foundation
import SwiftTreeSitter
import TreeSitterJSON
import TreeSitterJavaScript
import TreeSitterMarkdown
import TreeSitterPython
import TreeSitterSwift
import TreeSitterTSX
import TreeSitterTypeScript

/// One entry per grammar package. Adding a language = one SPM dependency + one case here.
enum SpikeLanguage: String, CaseIterable, Sendable {
    case swift, typescript, tsx, javascript, python, json, markdown

    struct Loaded {
        let language: Language
        let highlights: Query
    }

    enum LoadError: Error { case queriesMissing(String) }

    func load() throws -> Loaded {
        switch self {
        case .swift:
            return try make(tree_sitter_swift(), bundles: ["TreeSitterSwift_TreeSitterSwift"])
        case .javascript:
            return try make(tree_sitter_javascript(), bundles: ["TreeSitterJavaScript_TreeSitterJavaScript"])
        case .typescript:
            // The TypeScript grammar's highlights.scm only holds the additions; it inherits JavaScript's.
            return try make(
                tree_sitter_typescript(),
                bundles: ["TreeSitterJavaScript_TreeSitterJavaScript", "TreeSitterTypeScript_TreeSitterTypeScript"],
                dropJSX: true
            )
        case .tsx:
            return try make(
                tree_sitter_tsx(),
                bundles: ["TreeSitterJavaScript_TreeSitterJavaScript", "TreeSitterTypeScript_TreeSitterTSX"]
            )
        case .python:
            return try make(tree_sitter_python(), bundles: ["TreeSitterPython_TreeSitterPython"])
        case .json:
            return try make(tree_sitter_json(), bundles: ["TreeSitterJSON_TreeSitterJSON"])
        case .markdown:
            // Block grammar only. Inline markup needs the second grammar (tree_sitter_markdown_inline) run as an
            // injection, which this spike does not implement.
            return try make(tree_sitter_markdown(), bundles: ["TreeSitterMarkdown_TreeSitterMarkdown"])
        }
    }

    private func make(_ pointer: OpaquePointer, bundles: [String], dropJSX: Bool = false) throws -> Loaded {
        let language = Language(pointer)
        var source = ""
        for bundle in bundles {
            guard let url = Self.queriesURL(bundle: bundle)?.appendingPathComponent("highlights.scm"),
                  var text = try? String(contentsOf: url, encoding: .utf8)
            else { throw LoadError.queriesMissing(bundle) }
            if dropJSX {
                // JavaScript's highlights mention JSX node types that the plain TypeScript grammar lacks.
                text = text.split(separator: "\n", omittingEmptySubsequences: false)
                    .filter { !$0.contains("jsx_") }
                    .joined(separator: "\n")
            }
            source += text + "\n"
        }
        return Loaded(language: language, highlights: try Query(language: language, data: Data(source.utf8)))
    }

    /// SwiftPM puts each grammar's `queries` directory into `<Package>_<Target>.bundle` next to the executable
    /// (or in Contents/Resources of an app).
    private static func queriesURL(bundle name: String) -> URL? {
        let candidates = [
            Bundle.main.resourceURL,
            Bundle.main.bundleURL,
            Bundle.main.executableURL?.deletingLastPathComponent(),
        ]
        for base in candidates.compactMap({ $0 }) {
            let bundleURL = base.appendingPathComponent("\(name).bundle")
            for sub in ["Contents/Resources/queries", "queries"] {
                let url = bundleURL.appendingPathComponent(sub)
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }
}
