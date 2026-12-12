import Foundation
import Observation

/// Find and replace in one editor. Owned by `CodeEditorController`; a find bar observes it and calls its methods.
///
/// Matches are recomputed lazily after the text changes. The current match is always the match that equals the
/// editor's first selection, so it follows the cursor without any state of its own.
@MainActor
@Observable
public final class FindSession {
    public struct State: Equatable, Sendable {
        /// Number of matches found, at most `FindSession.matchLimit`.
        public var matchCount = 0
        /// Zero-based index of the match the selection is on, if it is on one.
        public var currentIndex: Int?
        /// There are more matches than `matchCount`, or the search was cut short.
        public var isTruncated = false
        /// A problem to show next to the query, such as an invalid regular expression.
        public var message: String?
    }

    /// Matches beyond this many are not collected; `State.isTruncated` is set instead.
    public static let matchLimit = 20_000
    /// Seconds an incremental search may take before it is cut short.
    static let searchBudget: TimeInterval = 0.5
    /// Seconds Replace All may spend finding matches before it gives up without changing anything.
    static let replaceAllBudget: TimeInterval = 5

    public private(set) var query = ""
    public private(set) var options = FindOptions()
    /// The replacement text. In regex mode `$1`…`$9` insert capture groups.
    public var replacement = ""
    public private(set) var isVisible = false
    public private(set) var showsReplace = false
    public private(set) var state = State()
    /// Bumped whenever the find bar should put keyboard focus in its query field.
    public private(set) var focusRequest = 0

    @ObservationIgnored weak var controller: CodeEditorController?
    @ObservationIgnored private var matches: [NSRange] = []
    @ObservationIgnored private var regex: NSRegularExpression?
    @ObservationIgnored private var isStale = false

    init() {}

    // MARK: Showing and hiding

    /// Shows the find bar (⌘F), with the replace row too when `replace` is set (⌥⌘F). When the text has
    /// keyboard focus, a selection within one line becomes the query.
    public func show(replace: Bool = false) {
        if !isVisible { showsReplace = false }
        if replace { showsReplace = true }
        isVisible = true
        if let seed = controller?.findSeed(), seed != query {
            query = seed
            isStale = true
        }
        refreshIfNeeded()
        focusRequest += 1
        controller?.findVisibilityDidChange()
    }

    /// Hides the find bar and its highlights and returns keyboard focus to the text (Esc).
    public func close() {
        guard isVisible else { return }
        isVisible = false
        controller?.findVisibilityDidChange()
    }

    // MARK: Query

    /// Sets the query and moves to the first match at or after the cursor.
    public func setQuery(_ query: String) {
        guard query != self.query else { return }
        self.query = query
        searchAgain()
    }

    public func setOptions(_ options: FindOptions) {
        guard options != self.options else { return }
        self.options = options
        searchAgain()
    }

    private func searchAgain() {
        isStale = true
        refreshIfNeeded()
        if let controller, !matches.isEmpty {
            select(firstIndex(startingAtOrAfter: controller.primarySelection.location) ?? 0)
        }
        controller?.scheduleDecorationUpdate()
    }

    // MARK: Navigation

    /// Selects the next match after the selection, wrapping to the first (⌘G).
    public func findNext() {
        refreshIfNeeded()
        guard let controller, !matches.isEmpty else { return }
        select(firstIndex(startingAtOrAfter: controller.primarySelection.upperBound) ?? 0)
    }

    /// Selects the previous match before the selection, wrapping to the last (⇧⌘G).
    public func findPrevious() {
        refreshIfNeeded()
        guard let selection = controller?.primarySelection, !matches.isEmpty else { return }
        // Matches do not overlap, so their ends are sorted like their starts.
        let after = partitionIndex { $0.upperBound > selection.location }
        select(after > 0 ? after - 1 : matches.count - 1)
    }

    // MARK: Replacing

    /// Replaces the current match and moves to the next one. When the selection is not on a match, only moves
    /// to the next match, so the user sees what would be replaced first.
    public func replaceCurrent() {
        refreshIfNeeded()
        guard let controller, let regex, !matches.isEmpty else { return }
        guard let index = state.currentIndex, matches.indices.contains(index) else {
            findNext()
            return
        }
        let text = controller.text as NSString
        let match = matches[index]
        let string = TextSearch.replacement(
            for: match, of: regex, in: text, template: replacement, isRegex: options.isRegex)
        let cursor = NSRange(location: match.location + (string as NSString).length, length: 0)
        guard controller.apply(TextEdit(range: match, replacement: string, selections: [cursor])) else { return }
        findNext()
    }

    /// Replaces every match in one undo step and returns how many were replaced.
    @discardableResult
    public func replaceAll() -> Int {
        refreshIfNeeded()
        guard let controller, let regex else { return 0 }
        let text = controller.text as NSString
        guard
            let replacements = TextSearch.replacements(
                of: regex, in: text, template: replacement, isRegex: options.isRegex,
                budget: Self.replaceAllBudget)
        else {
            state.message = "Replace All stopped: this pattern takes too long"
            return 0
        }
        let cursor = EditCommands.mapOffset(
            controller.primarySelection.location, through: replacements, stickLeft: false)
        // Replacing text may join lines; that is what was asked for, unlike in the line commands.
        let edit = TextEdit.composing(
            replacements, in: text, selections: [NSRange(location: cursor, length: 0)], keepingLineBreaks: false)
        guard controller.apply(edit) else { return 0 }
        refreshIfNeeded()
        return replacements.count
    }

    // MARK: Matches

    /// The match the selection is on.
    var currentMatch: NSRange? { state.currentIndex.flatMap { matches.indices.contains($0) ? matches[$0] : nil } }

    /// Up to `limit` matches that intersect `range`.
    func matches(in range: NSRange, limit: Int) -> [NSRange] {
        var result: [NSRange] = []
        var index = partitionIndex { $0.upperBound > range.location }
        while index < matches.count, matches[index].location < range.upperBound, result.count < limit {
            result.append(matches[index])
            index += 1
        }
        return result
    }

    /// The text changed: the matches are out of date until someone needs them.
    func textDidChange() {
        isStale = true
    }

    func selectionDidChange() {
        guard !isStale else { return }
        let index = indexOfSelectedMatch()
        if state.currentIndex != index { state.currentIndex = index }
    }

    /// Brings `state` up to date with the text now. After an edit the session searches again by itself only
    /// when it is next used, or on the next run-loop turn while the find bar is visible.
    public func refresh() {
        refreshIfNeeded()
    }

    /// Searches again if the text or the query changed since the last search.
    func refreshIfNeeded() {
        guard isStale else { return }
        isStale = false
        matches = []
        regex = nil
        var new = State()
        defer { if new != state { state = new } }
        guard let controller, !query.isEmpty else { return }
        do {
            regex = try TextSearch.compile(query, options: options)
        } catch {
            new.message = "Invalid regular expression"
            return
        }
        guard let regex else { return }
        let outcome = TextSearch.matches(
            of: regex, in: controller.text as NSString, limit: Self.matchLimit, budget: Self.searchBudget)
        matches = outcome.ranges
        new.matchCount = matches.count
        new.isTruncated = outcome.isTruncated || outcome.timedOut
        if outcome.timedOut { new.message = "Search stopped: this pattern takes too long" }
        new.currentIndex = indexOfSelectedMatch()
    }

    private func select(_ index: Int) {
        guard matches.indices.contains(index) else { return }
        controller?.selectAndReveal(matches[index])
        if state.currentIndex != index { state.currentIndex = index }
    }

    private func indexOfSelectedMatch() -> Int? {
        guard let selection = controller?.selectedRanges.first, selection.length > 0 else { return nil }
        let index = partitionIndex { $0.location >= selection.location }
        return index < matches.count && matches[index] == selection ? index : nil
    }

    private func firstIndex(startingAtOrAfter offset: Int) -> Int? {
        let index = partitionIndex { $0.location >= offset }
        return index < matches.count ? index : nil
    }

    /// The index of the first match for which `predicate` holds, given that it holds for a suffix of the
    /// sorted matches; `matches.count` when it holds for none.
    private func partitionIndex(where predicate: (NSRange) -> Bool) -> Int {
        var low = 0
        var high = matches.count
        while low < high {
            let middle = (low + high) / 2
            if predicate(matches[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
