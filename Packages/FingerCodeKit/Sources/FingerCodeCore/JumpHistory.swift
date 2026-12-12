/// Where the reader has jumped from, so they can go back and forward again, as in a browser.
public struct JumpHistory<Place: Equatable & Sendable>: Sendable {
    private var back: [Place] = []
    private var forward: [Place] = []
    private let limit = 100

    public init() {}

    public var canGoBack: Bool { !back.isEmpty }
    public var canGoForward: Bool { !forward.isEmpty }

    /// Call before a jump. A new jump drops whatever "forward" held.
    public mutating func willJump(from place: Place?, to target: Place) {
        guard let place, place != target else { return }
        if back.last != place { back.append(place) }
        if back.count > limit { back.removeFirst(back.count - limit) }
        forward.removeAll()
    }

    /// The place to go back to, remembering `current` for going forward.
    public mutating func goBack(from current: Place?) -> Place? {
        guard let target = back.popLast() else { return nil }
        if let current, current != target { forward.append(current) }
        return target
    }

    public mutating func goForward(from current: Place?) -> Place? {
        guard let target = forward.popLast() else { return nil }
        if let current, current != target { back.append(current) }
        return target
    }
}
