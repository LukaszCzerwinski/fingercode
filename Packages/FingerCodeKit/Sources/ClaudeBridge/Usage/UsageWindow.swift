import Foundation

/// Use within one rolling limit window, worked out from local transcripts.
///
/// Claude's subscription limits are counted in windows that open with the first request and close a fixed
/// time later. The account's real meter is not readable from disk, so this reconstructs the window from the
/// responses recorded on this machine: it knows when the window resets and how much was used here, not
/// what fraction of the allowance that is.
public struct UsageWindow: Sendable, Equatable {
    public var start: Date
    public var end: Date
    public var usage: TokenUsage
    public var responseCount: Int
    /// Usage by model name, largest first.
    public var byModel: [ModelUsage]

    public struct ModelUsage: Sendable, Equatable, Identifiable {
        public var model: String
        public var usage: TokenUsage
        public var id: String { model }
    }

    /// What one session used in the window, its subagents included.
    public struct SessionUse: Sendable, Equatable {
        public var usage = TokenUsage.zero
        /// The part of `usage` its subagents used.
        public var subagentUsage = TokenUsage.zero
        /// See `UsageWeight`.
        public var weight = 0.0
    }

    /// Use by session id.
    public var bySession: [String: SessionUse] = [:]
    /// The weight of everything in the window.
    public var weight = 0.0

    /// The part of the window's use, 0…1, that one session accounts for: of what was used on this Mac.
    public func share(ofSession id: String) -> Double? {
        guard weight > 0, let use = bySession[id] else { return nil }
        return min(1, use.weight / weight)
    }

    public static let fiveHours: TimeInterval = 5 * 3600

    /// The window that is open at `now`, or nil when the last one has closed (the next request opens a
    /// new one). A window is taken to open at the top of the hour of its first response, the convention
    /// usage tools follow; the account's real window can differ by up to an hour. A response that comes
    /// after a window has closed opens the next.
    public static func active(
        records: [UsageRecord], now: Date, length: TimeInterval = fiveHours, calendar: Calendar = .current
    ) -> UsageWindow? {
        var window: UsageWindow?
        for record in records.sorted(by: { $0.date < $1.date }) where record.date <= now {
            if var open = window, record.date < open.end {
                open.add(record)
                window = open
            } else {
                let start = calendar.dateInterval(of: .hour, for: record.date)?.start ?? record.date
                var opened = UsageWindow(
                    start: start, end: start.addingTimeInterval(length), usage: .zero, responseCount: 0, byModel: [])
                opened.add(record)
                window = opened
            }
        }
        guard let window, window.end > now else { return nil }
        return window
    }

    /// Tokens that count against output-weighted limits most directly: what was sent fresh and what was
    /// written. Cache reads are cheap and are left out of this figure.
    public var billableTokens: Int { usage.input + usage.output + usage.cacheCreation }

    public func remaining(at now: Date) -> TimeInterval { max(0, end.timeIntervalSince(now)) }

    /// How far through the window `now` is, 0…1.
    public func elapsedFraction(at now: Date) -> Double {
        let length = end.timeIntervalSince(start)
        return length > 0 ? min(1, max(0, now.timeIntervalSince(start) / length)) : 0
    }

    private mutating func add(_ record: UsageRecord) {
        usage += record.usage
        responseCount += 1
        let model = record.model ?? "unknown"
        if let index = byModel.firstIndex(where: { $0.model == model }) {
            byModel[index].usage += record.usage
        } else {
            byModel.append(ModelUsage(model: model, usage: record.usage))
        }
        byModel.sort { $0.usage.total > $1.usage.total }
        weight += record.weight
        if let session = record.sessionID {
            var use = bySession[session] ?? SessionUse()
            use.usage += record.usage
            if record.isSubagent { use.subagentUsage += record.usage }
            use.weight += record.weight
            bySession[session] = use
        }
    }
}
