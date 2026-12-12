import CoreGraphics

/// How the agents panel and the editor share a project window's width. The divider between them can be
/// dragged past the point where the editor would get too narrow to use: from there the editor keeps its
/// width and slides out of view, and let go far enough it is put away, with only its edge showing.
public struct PanelSplit: Equatable, Sendable {
    public static let agentMinimum: CGFloat = 320
    public static let agentDefault: CGFloat = 430
    public static let editorMinimum: CGFloat = 360
    /// What stays in view of an editor that is put away: enough to see it is there and to click it back.
    public static let peek: CGFloat = 44
    public static let divider: CGFloat = 1

    /// The width the two share.
    public var total: CGFloat
    /// The agents panel's width while the editor is beside it.
    public var agentWidth: CGFloat
    /// Whether the editor is put away.
    public var isTucked: Bool
    /// Where the divider is being dragged to, while it is.
    public var dragged: CGFloat?

    public init(total: CGFloat, agentWidth: CGFloat?, isTucked: Bool, dragged: CGFloat? = nil) {
        self.total = total
        self.agentWidth = agentWidth ?? Self.agentDefault
        self.isTucked = isTucked
        self.dragged = dragged
    }

    /// The widest the agents panel gets with the whole editor still beside it.
    public var boundary: CGFloat { max(Self.agentMinimum, total - Self.editorMinimum - Self.divider) }

    /// The agents panel's width with the editor put away.
    public var tuckedWidth: CGFloat { max(Self.agentMinimum, total - Self.peek) }

    /// The agents panel's width beside the editor, kept to what the window has room for.
    public var besideWidth: CGFloat {
        let wanted = dragged ?? agentWidth
        return min(max(wanted, Self.agentMinimum), boundary)
    }

    /// Where the divider is now.
    public var shownWidth: CGFloat {
        if let dragged { return min(max(dragged, Self.agentMinimum), tuckedWidth) }
        return isTucked ? tuckedWidth : besideWidth
    }

    /// The editor's width. It does not follow the divider past `boundary`, so nothing in it is laid out
    /// again while it slides away or comes back.
    public var editorWidth: CGFloat { max(Self.editorMinimum, total - besideWidth - Self.divider) }

    /// How far the editor is put away: 0 beside the panel, 1 with only its edge showing.
    public var cover: CGFloat {
        let room = tuckedWidth - besideWidth
        guard room > 0 else { return 0 }
        return min(max((shownWidth - besideWidth) / room, 0), 1)
    }

    /// Whether a drag let go here puts the editor away: less than half of the narrowest editor shows.
    public var tucksWhenReleased: Bool {
        guard dragged != nil else { return isTucked }
        return total - shownWidth < Self.editorMinimum / 2
    }

    /// Ends a drag: the editor is put away, or the divider stays where it was let go (at the nearest
    /// place where the editor is whole). Putting away keeps the width from before, to come back to.
    public mutating func endDrag() {
        guard dragged != nil else { return }
        if tucksWhenReleased {
            isTucked = true
        } else {
            agentWidth = besideWidth
            isTucked = false
        }
        dragged = nil
    }
}
