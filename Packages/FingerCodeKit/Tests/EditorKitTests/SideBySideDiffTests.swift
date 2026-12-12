import Testing

@testable import EditorKit

@Suite struct SideBySideDiffTests {
    @Test func aReplacementSitsOppositeAndTheLongerSideRunsOn() {
        let diff = LineDiff(old: "a\nb\nc\nd", new: "a\nB\nC\nX\nd", context: 3)
        let rows = SideBySide.rows(for: diff.hunks.flatMap(\.lines))
        #expect(rows.map { $0.left?.text } == ["a", "b", "c", nil, "d"])
        #expect(rows.map { $0.right?.text } == ["a", "B", "C", "X", "d"])
        #expect(rows.map { $0.left?.isChanged } == [false, true, true, nil, false])
        #expect(rows[3].right?.number == 4)
        #expect(rows[4].left?.number == 4)
        #expect(rows[4].right?.number == 5)
    }

    @Test func pureAdditionsAndRemovalsLeaveTheOtherSideBlank() {
        let added = SideBySide.rows(for: LineDiff(old: "a", new: "a\nb").hunks.flatMap(\.lines))
        #expect(added.last?.left == nil)
        #expect(added.last?.right?.text == "b")
        let removed = SideBySide.rows(for: LineDiff(old: "a\nb", new: "a").hunks.flatMap(\.lines))
        #expect(removed.last?.right == nil)
        #expect(removed.last?.left?.text == "b")
    }

    @Test func twoSeparateChangesAreNotPairedWithEachOther() {
        let lines = [
            DiffLine(id: 0, kind: .added, text: "new", oldNumber: nil, newNumber: 1),
            DiffLine(id: 1, kind: .removed, text: "old", oldNumber: 1, newNumber: nil),
        ]
        let rows = SideBySide.rows(for: lines)
        #expect(rows.count == 2)
        #expect(rows[0].left == nil)
        #expect(rows[1].right == nil)
    }
}
