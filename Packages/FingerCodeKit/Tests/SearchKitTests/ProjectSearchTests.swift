import Foundation
import Testing

@testable import SearchKit

@Suite struct ProjectSearchTests {
    @Test func matchesCarryLineColumnAndAPreview() throws {
        let text = "import Foundation\n\n    func area() -> Double {\n        return area() * 2\n}\n"
        let expression = try ProjectSearchQuery(text: "area").expression()
        let matches = ProjectSearch.matches(of: expression, in: text)
        #expect(matches.map(\.line) == [3, 4])
        #expect(matches.map(\.column) == [10, 16])
        #expect(matches[0].preview == "func area() -> Double {")
        #expect((matches[0].preview as NSString).substring(with: matches[0].previewRange) == "area")
    }

    @Test func caseWordsAndRegexOptions() throws {
        let text = "Area area areas AREA\n"
        func count(_ query: ProjectSearchQuery) throws -> Int {
            ProjectSearch.matches(of: try query.expression(), in: text).count
        }
        #expect(try count(.init(text: "area")) == 4)
        #expect(try count(.init(text: "area", isCaseSensitive: true)) == 2)
        #expect(try count(.init(text: "area", matchesWholeWords: true)) == 3)
        #expect(try count(.init(text: "a.e", isRegex: true, isCaseSensitive: true)) == 2)
        #expect(try count(.init(text: "a.e")) == 0)
        #expect(throws: (any Error).self) { try ProjectSearchQuery(text: "(", isRegex: true).expression() }
    }

    @Test func aLongLineIsCutAroundTheMatch() throws {
        let text = String(repeating: "x", count: 500) + "needle" + String(repeating: "y", count: 500)
        let match = try #require(
            ProjectSearch.matches(of: try ProjectSearchQuery(text: "needle").expression(), in: text).first)
        #expect(match.column == 501)
        #expect(match.preview.utf16.count == 240)
        #expect((match.preview as NSString).substring(with: match.previewRange) == "needle")
    }

    @Test func globsFilterByNameFolderOrPath() {
        let query = ProjectSearchQuery(text: "x", include: ["*.swift", "docs/"], exclude: ["Tests", "src/gen/*"])
        #expect(query.accepts("src/Shape.swift"))
        #expect(query.accepts("docs/guide/intro.md"))
        #expect(!query.accepts("src/app.ts"))
        #expect(!query.accepts("Tests/ShapeTests.swift"))
        #expect(!query.accepts("src/gen/Model.swift"))
        #expect(ProjectSearchQuery.patterns("*.swift, docs/  *.md") == ["*.swift", "docs/", "*.md"])
    }

    @Test func replaceTreatsTheTemplateLiterallyUnlessRegex() throws {
        let literal = ProjectSearchQuery(text: "a.b")
        #expect(try ProjectSearch.replacing(literal, with: "$1\\x", in: "a.b axb") == "$1\\x axb")
        let regex = ProjectSearchQuery(text: "(\\w+)\\(\\)", isRegex: true)
        #expect(try ProjectSearch.replacing(regex, with: "$1(value)", in: "area() name()") == "area(value) name(value)")
    }

    @Test func searchesFilesInAFolderAndSkipsBinaries() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "let total = 1\nlet other = total\n".write(
            to: root.appendingPathComponent("src/a.swift"), atomically: true, encoding: .utf8)
        try "nothing here\n".write(to: root.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        try Data([0x74, 0x6F, 0x74, 0x61, 0x6C, 0x00, 0x01]).write(to: root.appendingPathComponent("c.bin"))
        var files: [ProjectSearchFile] = []
        let stream = try ProjectSearch.results(
            for: .init(text: "total"), in: root, paths: ["src/a.swift", "b.txt", "c.bin", "missing.txt"])
        for await file in stream { files.append(file) }
        #expect(files.map(\.path) == ["src/a.swift"])
        #expect(files.first?.matches.map(\.line) == [1, 2])
    }
}

/// A measurement, not a check: `SEARCH_BENCH_DIR=<folder> SEARCH_BENCH_TEXT=<word> swift test -c release
/// --filter searchBenchmark` prints how long a search over that folder takes. Skipped without the variable.
@Test func searchBenchmark() async throws {
    guard let folder = ProcessInfo.processInfo.environment["SEARCH_BENCH_DIR"] else { return }
    let text = ProcessInfo.processInfo.environment["SEARCH_BENCH_TEXT"] ?? "return"
    let root = URL(fileURLWithPath: folder, isDirectory: true)
    var paths: [String] = []
    let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
    while let url = walker?.nextObject() as? URL {
        if url.path.contains("/.git/") { continue }
        if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            paths.append(String(url.path.dropFirst(root.path.count + 1)))
        }
    }
    for round in 1...3 {
        let clock = ContinuousClock()
        var files = 0
        var matches = 0
        let elapsed = try await clock.measure {
            for await file in try ProjectSearch.results(
                for: .init(text: text), in: root, paths: paths, matchLimit: .max)
            {
                files += 1
                matches += file.matches.count
            }
        }
        print("search round \(round): \(paths.count) files, \(matches) matches in \(files) files, \(elapsed)")
    }
}
