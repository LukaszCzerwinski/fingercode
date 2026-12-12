import Foundation
import Testing

@testable import EditorKit

@MainActor
@Suite struct SnippetHighlighterTests {
    @Test func fenceNamesMapToGrammars() {
        #expect(SnippetHighlighter.languageID(forFence: "ts") == "typescript")
        #expect(SnippetHighlighter.languageID(forFence: "Swift") == "swift")
        #expect(SnippetHighlighter.languageID(forFence: "python title=\"x.py\"") == "python")
        #expect(SnippetHighlighter.languageID(forFence: "go") == nil)
        #expect(SnippetHighlighter.languageID(forFence: nil) == nil)
    }

    @Test func coloursCommentsAndKeywordsAtTheirOffsets() throws {
        // The accented character checks that offsets are UTF-16, as the text system counts.
        let text = "let café = 1 // note\n"
        let spans = SnippetHighlighter.spans(in: text, fence: "swift", variant: .dark)
        let string = text as NSString
        let comment = try #require(spans.first { $0.isComment })
        #expect(string.substring(with: comment.range) == "// note")
        let keyword = try #require(spans.first { string.substring(with: $0.range) == "let" })
        #expect(keyword.color != comment.color)
        #expect(spans.allSatisfy { NSMaxRange($0.range) <= string.length })
    }

    @Test func aLanguageWithoutAGrammarStaysPlain() {
        #expect(SnippetHighlighter.spans(in: "package main", fence: "go", variant: .dark).isEmpty)
        #expect(SnippetHighlighter.spans(in: "x", fence: nil, variant: .light).isEmpty)
    }
}
