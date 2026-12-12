import Foundation
import Testing

@testable import EditorKit

@Suite struct LineDiffTests {
    @Test func identicalTextsProduceNoHunks() {
        let diff = LineDiff(old: "a\nb\n", new: "a\nb\n")
        #expect(diff.isEmpty && diff.added == 0 && diff.removed == 0)
    }

    @Test func replacedLineShowsAsRemovalThenAdditionWithLineNumbers() {
        let diff = LineDiff(old: "one\ntwo\nthree", new: "one\nTWO\nthree")
        #expect(diff.added == 1 && diff.removed == 1)
        let lines = diff.hunks[0].lines
        #expect(lines.map(\.kind) == [.context, .removed, .added, .context])
        #expect(lines[1].oldNumber == 2 && lines[1].newNumber == nil)
        #expect(lines[2].oldNumber == nil && lines[2].newNumber == 2)
    }

    @Test func distantChangesSplitIntoSeparateHunksWithContext() {
        let old = (1...40).map { "line \($0)" }
        var new = old
        new[2] = "changed early"
        new[35] = "changed late"
        let diff = LineDiff(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"), context: 2)
        #expect(diff.hunks.count == 2)
        #expect(diff.hunks[0].lines.first?.oldNumber == 1)
        #expect(diff.hunks[0].lines.count == 6)  // 2 before, removed, added, 2 after
    }

    @Test func detectsLanguagesByExtensionAndName() {
        #expect(Language.detect(for: URL(fileURLWithPath: "/x/App.swift")).id == "swift")
        #expect(Language.detect(for: URL(fileURLWithPath: "/x/view.TSX")).id == "tsx")
        #expect(Language.detect(for: URL(fileURLWithPath: "/x/Dockerfile.prod")).id == "dockerfile")
        #expect(Language.detect(for: URL(fileURLWithPath: "/x/Makefile")).id == "make")
        #expect(Language.detect(for: URL(fileURLWithPath: "/x/unknown.xyz")) == .plainText)
    }
}
