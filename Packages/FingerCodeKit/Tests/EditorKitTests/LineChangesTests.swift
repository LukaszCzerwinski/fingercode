import Testing

@testable import EditorKit

@Suite struct LineChangesTests {
    @Test func identicalTextHasNoMarks() {
        #expect(LineChanges.marks(old: "a\nb\n", new: "a\nb\n").isEmpty)
    }

    @Test func addedModifiedAndRemovedLines() {
        let old = "one\ntwo\nthree\nfour\nfive\n"
        let new = "one\nTWO\nthree\nfive\nsix\nseven\n"
        let marks = LineChanges.marks(old: old, new: new)
        #expect(marks[1] == .modified)
        #expect(marks[3] == .removedAbove)
        #expect(marks[4] == .added)
        #expect(marks[5] == .added)
        #expect(marks[0] == nil && marks[2] == nil)
    }

    @Test func aReplacementLongerThanWhatItReplaces() {
        let marks = LineChanges.marks(old: "a\nb\nc", new: "a\nx\ny\nz\nc")
        #expect(marks == [1: .modified, 2: .added, 3: .added])
    }

    @Test func aRemovalAtTheEndMarksTheLastLine() {
        #expect(LineChanges.marks(old: "a\nb\nc", new: "a") == [0: .removedAbove])
    }

    @Test func textAgainstAnEmptyFileReplacesItsOneEmptyLine() {
        #expect(LineChanges.marks(old: "", new: "a\nb") == [0: .modified, 1: .added])
    }
}
