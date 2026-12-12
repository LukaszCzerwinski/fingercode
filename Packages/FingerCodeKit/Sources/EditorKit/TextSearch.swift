import Foundation

/// How a search query is interpreted.
public struct FindOptions: Equatable, Sendable {
    public var isRegex: Bool
    public var isCaseSensitive: Bool
    public var isWholeWord: Bool

    public init(isRegex: Bool = false, isCaseSensitive: Bool = false, isWholeWord: Bool = false) {
        self.isRegex = isRegex
        self.isCaseSensitive = isCaseSensitive
        self.isWholeWord = isWholeWord
    }
}

/// Search and replace over an `NSString`. Every query, literal or not, runs as a regular expression so there
/// is one code path; a time budget stops patterns that backtrack without end.
enum TextSearch {
    struct Outcome {
        var ranges: [NSRange] = []
        /// More matches exist than `limit` allowed.
        var isTruncated = false
        /// The time budget ran out before the whole text was searched.
        var timedOut = false
    }

    /// Throws for an invalid regular expression. An empty query is the caller's business.
    static func compile(_ query: String, options: FindOptions) throws -> NSRegularExpression {
        var pattern = options.isRegex ? query : NSRegularExpression.escapedPattern(for: query)
        if options.isWholeWord { pattern = "\\b(?:" + pattern + ")\\b" }
        var flags: NSRegularExpression.Options = options.isRegex ? [.anchorsMatchLines] : []
        if !options.isCaseSensitive { flags.insert(.caseInsensitive) }
        return try NSRegularExpression(pattern: pattern, options: flags)
    }

    /// Calls `body` with every non-empty match, in order, until it returns false or `budget` seconds pass.
    /// Returns false when the budget ran out.
    private static func enumerate(
        _ regex: NSRegularExpression, in text: NSString, budget: TimeInterval,
        body: (NSTextCheckingResult) -> Bool
    ) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        var finished = true
        var calls = 0
        let range = NSRange(location: 0, length: text.length)
        regex.enumerateMatches(in: text as String, options: [.reportProgress], range: range) { result, flags, stop in
            calls += 1
            if flags.contains(.progress) || calls.isMultiple(of: 128),
                ProcessInfo.processInfo.systemUptime > deadline
            {
                finished = false
                stop.pointee = true
                return
            }
            if let result, result.range.length > 0, !body(result) { stop.pointee = true }
        }
        return finished
    }

    static func matches(
        of regex: NSRegularExpression, in text: NSString, limit: Int, budget: TimeInterval
    ) -> Outcome {
        var outcome = Outcome()
        let finished = enumerate(regex, in: text, budget: budget) { result in
            if outcome.ranges.count >= limit {
                outcome.isTruncated = true
                return false
            }
            outcome.ranges.append(result.range)
            return true
        }
        outcome.timedOut = !finished
        return outcome
    }

    /// What replaces one match. A literal search inserts `template` as it is; a regex search expands `$1`
    /// and friends from the match found again at `match`.
    static func replacement(
        for match: NSRange, of regex: NSRegularExpression, in text: NSString, template: String, isRegex: Bool
    ) -> String {
        guard isRegex, match.location >= 0, match.upperBound <= text.length else { return template }
        let string = text as String
        let tail = NSRange(location: match.location, length: text.length - match.location)
        let options: NSRegularExpression.MatchingOptions = [.anchored, .withTransparentBounds, .withoutAnchoringBounds]
        guard let result = regex.firstMatch(in: string, options: options, range: tail), result.range == match else {
            return template
        }
        return regex.replacementString(for: result, in: string, offset: 0, template: template)
    }

    /// The replacements for every match, or nil when the search did not finish within `budget`.
    static func replacements(
        of regex: NSRegularExpression, in text: NSString, template: String, isRegex: Bool, budget: TimeInterval
    ) -> [Replacement]? {
        let string = text as String
        var replacements: [Replacement] = []
        let finished = enumerate(regex, in: text, budget: budget) { result in
            let replacement =
                isRegex ? regex.replacementString(for: result, in: string, offset: 0, template: template) : template
            replacements.append(Replacement(result.range, replacement))
            return true
        }
        return finished ? replacements : nil
    }
}
