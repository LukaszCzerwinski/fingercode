import Testing

@testable import GitKit

@Suite struct ConflictTextTests {
    private let file = """
        one
        <<<<<<< HEAD
        mine
        =======
        theirs a
        theirs b
        >>>>>>> feature
        two
        <<<<<<< HEAD
        x
        ||||||| base
        o
        =======
        y
        >>>>>>> feature
        three

        """

    @Test func conflictsAreTakenApart() {
        let text = ConflictText(file)
        #expect(text.conflicts.count == 2)
        #expect(text.conflicts[0].ours == "mine\n")
        #expect(text.conflicts[0].theirs == "theirs a\ntheirs b\n")
        #expect(text.conflicts[0].oursLabel == "HEAD")
        #expect(text.conflicts[0].theirsLabel == "feature")
        #expect(text.conflicts[0].base == nil)
        #expect(text.conflicts[1].base == "o\n")
    }

    @Test func choicesReplaceConflictsAndTheRestKeepsItsMarkers() {
        let text = ConflictText(file)
        #expect(text.resolved(with: [:]) == file)
        #expect(text.resolved(with: [0: .theirs, 1: .both]) == "one\ntheirs a\ntheirs b\ntwo\nx\ny\nthree\n")
        let half = text.resolved(with: [0: .ours])
        #expect(half.hasPrefix("one\nmine\ntwo\n<<<<<<< HEAD\nx\n"))
        #expect(ConflictText(half).conflicts.count == 1)
    }

    @Test func lineEndingsAndUnclosedMarkersAreKept() {
        let windows = "a\r\n<<<<<<< HEAD\r\nm\r\n=======\r\nt\r\n>>>>>>> b\r\nz"
        #expect(ConflictText(windows).resolved(with: [0: .theirs]) == "a\r\nt\r\nz")
        let unclosed = "a\n<<<<<<< HEAD\nm\n=======\nt\n"
        #expect(ConflictText(unclosed).conflicts.isEmpty)
        #expect(ConflictText(unclosed).resolved(with: [:]) == unclosed)
        #expect(ConflictText("a\n=======\nb\n").conflicts.isEmpty)
    }
}
