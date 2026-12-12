import Testing

@testable import FingerCodeCore

@Suite struct PanelSplitTests {
    @Test func besideEachOtherTheTwoShareTheWidth() {
        let split = PanelSplit(total: 1200, agentWidth: 500, isTucked: false)
        #expect(split.shownWidth == 500)
        #expect(split.editorWidth == 699)
        #expect(split.cover == 0)
        // Nothing saved yet: the usual width.
        #expect(PanelSplit(total: 1200, agentWidth: nil, isTucked: false).shownWidth == PanelSplit.agentDefault)
    }

    @Test func aWidthTheWindowHasNoRoomForIsHeldBack() {
        // Saved in a wider window: the editor still gets its least.
        let split = PanelSplit(total: 800, agentWidth: 700, isTucked: false)
        #expect(split.shownWidth == 439)
        #expect(split.editorWidth == PanelSplit.editorMinimum)
        #expect(PanelSplit(total: 1200, agentWidth: 100, isTucked: false).shownWidth == PanelSplit.agentMinimum)
    }

    @Test func draggingPastTheEditorsLeastSlidesItAway() {
        var split = PanelSplit(total: 1200, agentWidth: 500, isTucked: false)
        split.dragged = 700
        #expect(split.shownWidth == 700)
        #expect(split.editorWidth == 499)
        #expect(split.cover == 0)
        // Past the boundary the editor keeps its width and the cover grows.
        split.dragged = 1000
        #expect(split.shownWidth == 1000)
        #expect(split.editorWidth == PanelSplit.editorMinimum)
        #expect(split.cover > 0.4 && split.cover < 0.6)
        // Never past the edge that stays in view.
        split.dragged = 5000
        #expect(split.shownWidth == 1156)
        #expect(split.cover == 1)
    }

    @Test func lettingGoPutsTheEditorAwayOrLeavesItWhole() {
        var split = PanelSplit(total: 1200, agentWidth: 500, isTucked: false)
        // Most of the editor still shows: it comes back whole, at its least.
        split.dragged = 900
        #expect(!split.tucksWhenReleased)
        split.endDrag()
        #expect(!split.isTucked && split.agentWidth == 839 && split.dragged == nil)
        // Less than half shows: away it goes, and the width from before is kept to come back to.
        split.dragged = 1100
        #expect(split.tucksWhenReleased)
        split.endDrag()
        #expect(split.isTucked && split.agentWidth == 839)
        #expect(split.shownWidth == 1156 && split.cover == 1)
        #expect(split.editorWidth == PanelSplit.editorMinimum)
    }

    @Test func anEditorPutAwayIsDraggedOrClickedBack() {
        var split = PanelSplit(total: 1200, agentWidth: 500, isTucked: true)
        // Laid out at the width it comes back to.
        #expect(split.editorWidth == 699 && split.shownWidth == 1156)
        split.dragged = 600
        split.endDrag()
        #expect(!split.isTucked && split.agentWidth == 600)
        // A click only clears the flag.
        var clicked = PanelSplit(total: 1200, agentWidth: 500, isTucked: true)
        clicked.isTucked = false
        #expect(clicked.shownWidth == 500 && clicked.cover == 0)
    }
}
