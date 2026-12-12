import Testing

@testable import FingerCodeCore

@Suite struct ScrollFollowTests {
    /// A list in a viewport 500 points high, and what one change of its geometry asks for.
    private struct List {
        var follow = ScrollFollow()
        var now = ScrollFollow.Metrics(offset: 500, contentHeight: 1000, viewportHeight: 500)

        /// Returns whether the list should be moved to its end.
        mutating func change(
            offset: Double? = nil, content: Double? = nil, viewport: Double? = nil, byGesture: Bool = false
        ) -> Bool {
            let old = now
            if let offset { now.offset = offset }
            if let content { now.contentHeight = content }
            if let viewport { now.viewportHeight = viewport }
            return follow.update(from: old, to: now, userIsScrolling: byGesture)
        }
    }

    @Test func aListAtItsEndGoesAfterNewContent() {
        var list = List()
        // The reply grew by 300 points under the last line shown.
        let grew = list.change(content: 1300)
        #expect(grew && list.follow.isFollowing)
        // Arriving at the new end asks for nothing more.
        let arrived = list.change(offset: 800)
        #expect(!arrived && list.follow.isFollowing)
    }

    @Test func scrollingUpLetsGoAndComingBackTakesHoldAgain() {
        var list = List()
        // A mouse wheel: no gesture is reported, the offset just moves back.
        let wheeled = list.change(offset: 400)
        #expect(!wheeled && !list.follow.isFollowing)
        // New content no longer moves the list.
        let grew = list.change(content: 1400)
        #expect(!grew && !list.follow.isFollowing)
        // Scrolled down again, but not to the end.
        let nearer = list.change(offset: 700)
        #expect(!nearer && !list.follow.isFollowing)
        // At the end, within the slack.
        let back = list.change(offset: 890)
        #expect(!back && list.follow.isFollowing)
    }

    @Test func theListIsNeverMovedUnderAGesture() {
        var list = List()
        // Content arrives while the reader's fingers are on the trackpad, away from the end.
        _ = list.change(offset: 300, byGesture: true)
        let grew = list.change(content: 1300, byGesture: true)
        #expect(!grew && !list.follow.isFollowing)
        // A small nudge that stays at the end keeps hold.
        var held = List()
        let nudged = held.change(offset: 490, byGesture: true)
        #expect(!nudged && held.follow.isFollowing)
    }

    @Test func aShrinkingViewportKeepsTheEndInView() {
        // The prompt field grew by a line: the last 17 points went under it.
        var list = List()
        let line = list.change(viewport: 483)
        #expect(line && list.follow.isFollowing)
        // And by a lot at once: an answer card opened above the field.
        var other = List()
        let card = other.change(viewport: 300)
        #expect(card && other.follow.isFollowing)
    }

    @Test func layoutSettlingIsNotTakenForTheReader() {
        var list = List()
        // Rows above were measured again while content arrived: the offset moved back with the layout.
        let settled = list.change(offset: 480, content: 1400)
        #expect(settled && list.follow.isFollowing)
    }

    @Test func askingForTheEndAndBeingTakenAway() {
        var follow = ScrollFollow()
        follow.release()
        #expect(!follow.isFollowing)
        follow.follow()
        #expect(follow.isFollowing)
    }
}
