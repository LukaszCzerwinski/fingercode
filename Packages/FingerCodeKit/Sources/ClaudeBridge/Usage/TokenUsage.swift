import Foundation

/// The token counts Claude Code records with an API response (`message.usage` in a transcript).
public struct TokenUsage: Sendable, Equatable, Codable {
    /// Input tokens that were neither read from nor written to the prompt cache.
    public var input: Int
    public var output: Int
    public var cacheRead: Int
    public var cacheCreation: Int

    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheCreation: Int = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheCreation = cacheCreation
    }

    /// What the request put into the context window: everything the model read. Claude Code's own
    /// percentage is computed from the same three numbers.
    public var contextTokens: Int { input + cacheRead + cacheCreation }

    /// Every token of the request and the reply.
    public var total: Int { input + output + cacheRead + cacheCreation }

    public static let zero = TokenUsage()

    public static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            input: lhs.input + rhs.input, output: lhs.output + rhs.output,
            cacheRead: lhs.cacheRead + rhs.cacheRead, cacheCreation: lhs.cacheCreation + rhs.cacheCreation)
    }

    public static func += (lhs: inout TokenUsage, rhs: TokenUsage) {
        lhs = lhs + rhs
    }

    /// Reads a `usage` object. Nil when it carries none of the counts.
    init?(json: Any?) {
        guard let object = json as? [String: Any] else { return nil }
        func count(_ key: String) -> Int? { (object[key] as? NSNumber)?.intValue }
        let input = count("input_tokens")
        let output = count("output_tokens")
        let cacheRead = count("cache_read_input_tokens")
        let cacheCreation = count("cache_creation_input_tokens")
        guard input != nil || output != nil || cacheRead != nil || cacheCreation != nil else { return nil }
        self.init(
            input: input ?? 0, output: output ?? 0, cacheRead: cacheRead ?? 0, cacheCreation: cacheCreation ?? 0)
    }
}

/// How full a session's context window is.
public struct ContextUsage: Sendable, Equatable {
    public var usedTokens: Int
    public var windowTokens: Int

    public init(usedTokens: Int, windowTokens: Int) {
        self.usedTokens = usedTokens
        self.windowTokens = windowTokens
    }

    public var fraction: Double {
        windowTokens > 0 ? min(1, Double(usedTokens) / Double(windowTokens)) : 0
    }

    public var remainingTokens: Int { max(0, windowTokens - usedTokens) }

    /// How much attention the number deserves. Long contexts cost quality before they run out, so the
    /// first warning comes well before the window is full.
    public var level: Level {
        switch fraction {
        case ..<0.5: .comfortable
        case ..<0.75: .filling
        case ..<0.9: .high
        default: .critical
        }
    }

    public enum Level: Sendable, Equatable {
        case comfortable, filling, high, critical
    }
}

/// The size of a model's context window, as far as a transcript can tell.
public enum ContextWindow {
    public static let standard = 200_000
    public static let extended = 1_000_000

    /// A transcript names the model but not the window in use. Newer models have the extended window by
    /// default and older ones only with a `[1m]` suffix; a request that read more than the standard window
    /// proves the extended one whatever the name says.
    public static func size(model: String?, largestRequest: Int) -> Int {
        if largestRequest > standard { return extended }
        guard let model = model?.lowercased() else { return standard }
        if model.contains("[1m]") { return extended }
        return hasExtendedWindowByDefault(model) ? extended : standard
    }

    /// Model families and the first version of each that ships with the extended window.
    private static let extendedSince: [(family: String, major: Int, minor: Int)] = [
        ("fable", 0, 0), ("mythos", 0, 0), ("opus", 4, 7), ("sonnet", 5, 0), ("haiku", 5, 5),
    ]

    static func hasExtendedWindowByDefault(_ model: String) -> Bool {
        let parts = model.split(separator: "-").map(String.init)
        for rule in extendedSince {
            guard let index = parts.firstIndex(of: rule.family) else { continue }
            // `claude-opus-4-7`; a date stamp (`claude-opus-4-20250514`) is not a minor version, and
            // the old order (`claude-3-5-sonnet`) has no version after the family.
            let numbers = parts[(index + 1)...].prefix(2).map { Int($0) }
            guard let major = numbers.first ?? nil, major < 100 else { return rule.major == 0 }
            let minor = numbers.count > 1 ? (numbers[1].flatMap { $0 < 100 ? $0 : nil } ?? 0) : 0
            return (major, minor) >= (rule.major, rule.minor)
        }
        return false
    }
}

/// Token counts as people read them: `950`, `18.2k`, `182k`, `1.2M`.
public enum TokenCount {
    public static func short(_ count: Int) -> String {
        let value = Double(count)
        switch count {
        case ..<1_000: return "\(count)"
        case ..<100_000: return trimmed(value / 1_000) + "k"
        case ..<1_000_000: return "\(Int((value / 1_000).rounded()))k"
        default: return trimmed(value / 1_000_000) + "M"
        }
    }

    private static func trimmed(_ value: Double) -> String {
        let text = String(format: "%.1f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }
}
