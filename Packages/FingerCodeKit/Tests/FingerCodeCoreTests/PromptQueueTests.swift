import Testing

@testable import FingerCodeCore

@Suite struct PromptQueueTests {
    @Test func sendsOnePromptForEachStepThatEnds() {
        var queue = PromptQueue()
        queue.add("  first ")
        queue.add("second")
        #expect(queue.add("  \n") == nil)
        #expect(queue.items.map(\.text) == ["first", "second"])
        #expect(queue.stepEnded() == "first")
        #expect(queue.stepEnded() == "second")
        #expect(queue.stepEnded() == nil)
    }

    @Test func aStepThatBrokeHoldsTheQueueUntilItIsResumed() {
        var queue = PromptQueue()
        queue.stepBroke()
        #expect(!queue.isPaused, "Nothing waits, so there is nothing to hold")
        queue.add("next")
        queue.stepBroke()
        #expect(queue.isPaused)
        #expect(queue.stepEnded() == nil)
        // Resumed while the session works: the prompt goes when that step ends.
        #expect(queue.resume(sessionRests: false) == nil)
        #expect(queue.stepEnded() == "next")
        queue.add("again")
        queue.stepBroke()
        #expect(queue.resume(sessionRests: true) == "again")
        #expect(queue.isEmpty)
    }

    @Test func waitsWhileWorkGoesOnInTheBackground() {
        var queue = PromptQueue()
        queue.add("next")
        // Subagents still run: Claude Code will start a step of its own when they report.
        #expect(queue.stepEnded(backgroundWork: true) == nil)
        #expect(queue.isWaitingForBackground)
        #expect(queue.stepEnded(backgroundWork: true) == nil)
        #expect(queue.stepEnded() == "next")
        #expect(!queue.isWaitingForBackground)
        // Work that never ends (a server) is not waited for once the user says so.
        queue.add("now")
        _ = queue.stepEnded(backgroundWork: true)
        #expect(queue.resume(sessionRests: true) == "now")
        var empty = PromptQueue()
        let nothing = empty.stepEnded(backgroundWork: true)
        #expect(nothing == nil && !empty.isWaitingForBackground)
    }

    @Test func compactsOncePastTheThresholdAndAgainOnlyAfterComingUnderIt() {
        var compact = AutoCompact(threshold: 0.6)
        // Under it, no reading, past it, still past it after compacting, under it again, past it again.
        let answers = [0.5, nil, 0.61, 0.7, 0.2, 0.65].map { compact.stepEnded(contextFraction: $0) }
        #expect(answers == [false, false, true, false, false, true])
        var off = AutoCompact()
        let whenOff = off.stepEnded(contextFraction: 0.99)
        #expect(!whenOff)
    }

    @Test func promptsCanBeReorderedAndTakenOut() {
        var queue = PromptQueue()
        let ids = ["a", "b", "c"].compactMap { queue.add($0)?.id }
        queue.move(ids[2], by: -1)
        #expect(queue.items.map(\.text) == ["a", "c", "b"])
        queue.move(ids[0], by: -1)
        queue.move(ids[1], by: 5)
        #expect(queue.items.map(\.text) == ["a", "c", "b"])
        #expect(queue.remove(ids[1]) == "b")
        #expect(queue.remove(ids[1]) == nil)
        queue.stepBroke()
        queue.remove(ids[0])
        queue.remove(ids[2])
        #expect(!queue.isPaused, "An emptied queue is not left paused")
    }
}
