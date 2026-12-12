import Foundation
import Observation

/// The turns the user starred, per session. Kept in the app's own preferences: transcripts are not touched.
@MainActor
@Observable
public final class StarredTurns {
    private var bySession: [String: [String]]
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "starredTurns"
    /// Sessions beyond this many are forgotten, oldest first: transcripts expire too.
    private static let sessionLimit = 500

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
        bySession = stored
        order = defaults.stringArray(forKey: Self.key + "Order") ?? Array(stored.keys)
    }

    @ObservationIgnored private var order: [String]

    public func isStarred(_ turn: String, in session: String) -> Bool {
        bySession[session]?.contains(turn) ?? false
    }

    public func starred(in session: String) -> Set<String> { Set(bySession[session] ?? []) }

    public func toggle(_ turn: String, in session: String) {
        var turns = bySession[session] ?? []
        if let index = turns.firstIndex(of: turn) { turns.remove(at: index) } else { turns.append(turn) }
        bySession[session] = turns.isEmpty ? nil : turns
        order.removeAll { $0 == session }
        if !turns.isEmpty { order.append(session) }
        while order.count > Self.sessionLimit { bySession[order.removeFirst()] = nil }
        defaults.set(bySession, forKey: Self.key)
        defaults.set(order, forKey: Self.key + "Order")
    }
}
