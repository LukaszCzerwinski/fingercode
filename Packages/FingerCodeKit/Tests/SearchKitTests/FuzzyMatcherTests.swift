import Foundation
import Testing

@testable import SearchKit

@Suite struct FuzzyMatcherTests {
    private func score(_ query: String, _ path: String) -> Int? {
        FuzzyMatcher.match(FuzzyMatcher.prepare(query), in: IndexedPath(path))?.score
    }

    @Test func requiresAllCharactersInOrder() {
        #expect(score("abc", "a/b/c.txt") != nil)
        #expect(score("cba", "a/b/c.txt") == nil)
        #expect(score("toolong", "to.c") == nil)
    }

    @Test func aWordStartLaterInThePathDoesNotHideAnEarlierPlainMatch() {
        // Jumping to the "3" after an underscore would leave no room for the rest of the query.
        let path = IndexedPath("pkg59/module39/src/file_59_39_49.md")
        #expect(FuzzyMatcher.match(FuzzyMatcher.prepare("m39 59 49 md"), in: path) != nil)
    }

    @Test func fileNameMatchesBeatDirectoryMatches() throws {
        let inName = try #require(score("model", "Sources/App/AppModel.swift"))
        let inDirectory = try #require(score("model", "Sources/Model/Helpers/Util.swift"))
        #expect(inName > inDirectory)
    }

    @Test func wordStartsBeatScatteredLetters() throws {
        let camel = try #require(score("ftv", "App/FileTreeView.swift"))
        let scattered = try #require(score("ftv", "App/draftoverview.swift"))
        #expect(camel > scattered)
    }

    @Test func isCaseInsensitiveAndIgnoresSpaces() {
        #expect(score("APP model", "App/AppModel.swift") != nil)
    }

    @Test func reportsMatchPositionsForHighlighting() throws {
        let match = try #require(FuzzyMatcher.match(FuzzyMatcher.prepare("am"), in: IndexedPath("x/AppModel.swift")))
        #expect(match.positions == [2, 5])
    }

    @Test func parsesLineAndColumnSuffix() {
        #expect(QuickOpenQuery("main.swift:42") == QuickOpenQuery("main.swift:42"))
        #expect(QuickOpenQuery("main.swift:42").line == 42)
        #expect(QuickOpenQuery("main.swift:42:7").column == 7)
        #expect(QuickOpenQuery("main.swift:42").text == "main.swift")
        #expect(QuickOpenQuery("weird:name").text == "weird:name")
        #expect(QuickOpenQuery("plain").line == nil)
    }
}

@Suite struct FileIndexTests {
    @Test func ranksRecentsFirstAmongEqualsAndListsThemForEmptyQuery() async {
        let index = FileIndex()
        await index.replace(with: ["a/Thing.swift", "b/Thing.swift", "c/Other.swift"])
        let results = await index.search("thing", recents: ["b/Thing.swift"])
        #expect(results.map(\.path) == ["b/Thing.swift", "a/Thing.swift"])
        let empty = await index.search("", recents: ["c/Other.swift", "gone.swift", "a/Thing.swift"])
        #expect(empty.map(\.path) == ["c/Other.swift", "a/Thing.swift"])
    }

    @Test func searchesTwoHundredThousandPathsQuickly() async {
        let index = FileIndex()
        let paths = (0..<200_000).map { "packages/module\($0 % 500)/src/components/Widget\($0)View.tsx" }
        await index.replace(with: paths + ["packages/core/src/FingerCodeNeedle.swift"])
        let clock = ContinuousClock()
        var results: [QuickOpenResult] = []
        let elapsed = await clock.measure { results = await index.search("fcneedle") }
        #expect(results.first?.path == "packages/core/src/FingerCodeNeedle.swift")
        #expect(elapsed < .milliseconds(500), "search took \(elapsed)")
    }
}
