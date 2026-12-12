import Foundation

/// The completions on offer at one place in the text: what the server gave, narrowed by what has been
/// typed since, and which one is picked. Only the logic; `CompletionPanel` draws it.
struct CompletionOffer: Equatable {
    /// The most completions listed at once; a list longer than this is slower to read than typing on.
    static let limit = 40

    let all: [EditorCompletion]
    /// Where the identifier being completed starts. The offer ends when the cursor leaves it.
    let start: Int
    private(set) var shown: [EditorCompletion]
    private(set) var selected = 0

    /// Nil when nothing continues what is typed.
    init?(all: [EditorCompletion], start: Int, prefix: String) {
        let shown = Self.matching(all, prefix: prefix)
        guard !shown.isEmpty else { return nil }
        self.all = all
        self.start = start
        self.shown = shown
    }

    var chosen: EditorCompletion { shown[selected] }

    /// Narrows the list to what continues `prefix` and picks the first. Returns false when nothing is left.
    mutating func retype(_ prefix: String) -> Bool {
        shown = Self.matching(all, prefix: prefix)
        // The best match for what is typed now, not whatever was picked before.
        selected = 0
        return !shown.isEmpty
    }

    /// Moves the pick up or down, going round at the ends.
    mutating func move(by step: Int) {
        guard !shown.isEmpty else { return }
        selected = ((selected + step) % shown.count + shown.count) % shown.count
    }

    mutating func select(_ index: Int) {
        if shown.indices.contains(index) { selected = index }
    }

    /// The completions that continue what is typed, best first: those that start with it, nearest first,
    /// then those that contain it. With nothing typed, all of them in the server's order.
    static func matching(_ completions: [EditorCompletion], prefix: String) -> [EditorCompletion] {
        guard !prefix.isEmpty else { return Array(completions.prefix(limit)) }
        let typed = prefix.lowercased()
        // Among those that start with it: the same letter case first, then the shorter name, which is
        // the nearer one to what is typed. Otherwise the server's order stands.
        let starting = completions.enumerated()
            .filter { $0.element.label.lowercased().hasPrefix(typed) }
            .sorted { one, other in
                let (a, b) = (one.element.label, other.element.label)
                if a.hasPrefix(prefix) != b.hasPrefix(prefix) { return a.hasPrefix(prefix) }
                if a.count != b.count { return a.count < b.count }
                return one.offset < other.offset
            }
            .map(\.element)
        let containing = completions.filter {
            let label = $0.label.lowercased()
            return !label.hasPrefix(typed) && label.contains(typed)
        }
        return Array((starting + containing).prefix(limit))
    }

    /// Whether typing has reached a place where completions are worth asking for unasked: two letters
    /// of an identifier, or just after a dot.
    static func isWorthAsking(prefix: String, characterBefore: Character?) -> Bool {
        if prefix.isEmpty { return characterBefore == "." }
        return prefix.count >= 2 && !(prefix.first?.isNumber ?? true)
    }
}
