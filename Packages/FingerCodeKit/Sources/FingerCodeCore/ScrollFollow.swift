import CoreGraphics

/// Whether a list that grows at its end keeps showing the end. It does until the reader scrolls away,
/// and again once they are back at the end.
public struct ScrollFollow: Equatable, Sendable {
    /// What a scroll view says about itself.
    public struct Metrics: Equatable, Sendable {
        public var offset: CGFloat
        public var contentHeight: CGFloat
        public var viewportHeight: CGFloat

        public init(offset: CGFloat, contentHeight: CGFloat, viewportHeight: CGFloat) {
            self.offset = offset
            self.contentHeight = contentHeight
            self.viewportHeight = viewportHeight
        }

        /// How much of the content lies below what is shown.
        public var distanceFromEnd: CGFloat { max(0, contentHeight - viewportHeight - offset) }
    }

    /// How near the end still counts as being at it.
    public static let slack: CGFloat = 24

    public private(set) var isFollowing = true

    public init() {}

    /// The reader asked for the end.
    public mutating func follow() { isFollowing = true }

    /// The reader was taken somewhere else in the list.
    public mutating func release() { isFollowing = false }

    /// Takes a change in the list's geometry. Returns whether the list should now be moved to its end.
    ///
    /// Content that grows, or a viewport that shrinks, moves the end away without the offset changing:
    /// a followed list goes after it. An offset that moves back with the layout as it was is the reader
    /// scrolling up, whatever they scroll with; `userIsScrolling` says so outright where the scroll view
    /// reports gestures, and then the list is never moved under their fingers.
    public mutating func update(from old: Metrics, to new: Metrics, userIsScrolling: Bool) -> Bool {
        let layoutChanged = new.contentHeight != old.contentHeight || new.viewportHeight != old.viewportHeight
        if new.distanceFromEnd <= Self.slack {
            isFollowing = true
            return layoutChanged && !userIsScrolling && new.distanceFromEnd > 0.5
        }
        let movedBack = new.offset < old.offset - 0.5
        if userIsScrolling || (movedBack && !layoutChanged) {
            isFollowing = false
            return false
        }
        return isFollowing && layoutChanged
    }
}
