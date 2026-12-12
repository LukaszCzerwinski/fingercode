import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct JumpHistoryTests {
    @Test func backAndForwardRetraceJumps() {
        var history = JumpHistory<String>()
        #expect(history.goBack(from: "a") == nil)
        history.willJump(from: "a", to: "b")
        history.willJump(from: "b", to: "c")
        #expect(history.goBack(from: "c") == "b")
        #expect(history.goBack(from: "b") == "a")
        #expect(!history.canGoBack)
        #expect(history.goForward(from: "a") == "b")
        #expect(history.goForward(from: "b") == "c")
        #expect(!history.canGoForward)
    }

    @Test func aNewJumpDropsForwardAndNothingIsRecordedForStayingPut() {
        var history = JumpHistory<String>()
        history.willJump(from: nil, to: "a")
        history.willJump(from: "a", to: "a")
        #expect(!history.canGoBack)
        history.willJump(from: "a", to: "b")
        _ = history.goBack(from: "b")
        #expect(history.canGoForward)
        history.willJump(from: "a", to: "c")
        #expect(!history.canGoForward)
        #expect(history.goBack(from: "c") == "a")
    }
}

@Suite struct FileReferenceTests {
    @Test func readsPathsWithPositions() throws {
        let plain = try #require(FileReference("src/app.ts"))
        #expect(plain.path == "src/app.ts" && plain.line == nil)
        let line = try #require(FileReference("README.md:42"))
        #expect(line.path == "README.md" && line.line == 42 && line.column == nil)
        let column = try #require(FileReference(" /work/a/b.swift:42:7 "))
        #expect(column.path == "/work/a/b.swift" && column.line == 42 && column.column == 7)
        #expect(FileReference("Makefile") == nil)
        #expect(FileReference("src/Makefile")?.path == "src/Makefile")
    }

    @Test func leavesOrdinaryCodeAlone() {
        for text in ["perimeter()", "swift test", "let x = 1", "https://example.com/a.html", "2.5", "..", ".", ""] {
            #expect(FileReference(text) == nil, "\(text)")
        }
    }

    @Test func resolvesAgainstTheProjectAndRoundTripsThroughALink() throws {
        let root = URL(fileURLWithPath: "/work/demo")
        #expect(FileReference("src/my file.ts:3") == nil)
        let reference = try #require(FileReference("src/a.ts:3:9"))
        #expect(reference.url(relativeTo: root).path == "/work/demo/src/a.ts")
        #expect(FileReference("/tmp/x.txt")?.url(relativeTo: root).path == "/tmp/x.txt")
        let spaced = URL(fileURLWithPath: "/work/demo/a b/c.ts")
        let link = try #require(FileReference.link(to: spaced, line: 3, column: nil))
        let target = try #require(FileReference.target(of: link))
        #expect(target.file.path == "/work/demo/a b/c.ts" && target.line == 3 && target.column == nil)
        #expect(FileReference.target(of: URL(fileURLWithPath: "/x")) == nil)
    }
}

@MainActor
@Suite struct StarredTurnsTests {
    @Test func starsToggleAndSurviveAReload() throws {
        let name = "fingercode-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let stars = StarredTurns(defaults: defaults)
        #expect(!stars.isStarred("t1", in: "s"))
        stars.toggle("t1", in: "s")
        stars.toggle("t2", in: "s")
        stars.toggle("t1", in: "other")
        stars.toggle("t2", in: "s")
        #expect(stars.starred(in: "s") == ["t1"])
        let reloaded = StarredTurns(defaults: defaults)
        #expect(reloaded.isStarred("t1", in: "s") && reloaded.isStarred("t1", in: "other"))
        reloaded.toggle("t1", in: "s")
        #expect(StarredTurns(defaults: defaults).starred(in: "s").isEmpty)
    }
}
