import Foundation

/// How much a response weighs against the others, for sharing use out between sessions and models.
///
/// The account's limits are not counted in plain tokens: a token written costs several read, a token
/// read from the cache a fraction, and a large model more than a small one. Anthropic does not publish
/// the limits' own formula, so the list prices of the API stand in for it: they are the one public
/// statement of what each kind of token is worth. The result is a share, never an amount of money.
public enum UsageWeight {
    /// Price of a model's input, in dollars per million tokens. Output is five times that, a cache
    /// write 1.25 times and a cache read a tenth, for every model.
    private static let inputPrices: [(prefix: String, price: Double)] = [
        ("claude-fable-5-2", 8), ("claude-mythos-5-2", 8), ("claude-fable", 10), ("claude-mythos", 10),
        ("claude-opus-5-5", 4), ("claude-opus", 5),
        ("claude-sonnet-5", 2), ("claude-sonnet", 3),
        ("claude-haiku-5", 0.1), ("claude-haiku", 1),
    ]
    /// For a model this table does not know: the middle of the range.
    private static let unknownPrice = 3.0

    static func inputPrice(model: String?) -> Double {
        guard let model = model?.lowercased() else { return unknownPrice }
        // The longest prefix that fits: `claude-opus-5-5` before `claude-opus`.
        let match = inputPrices.filter { model.hasPrefix($0.prefix) }.max { $0.prefix.count < $1.prefix.count }
        if let match { return match.price }
        // Names in the older order (`claude-3-5-sonnet`) or with a provider's prefix.
        for (family, price) in [("fable", 10.0), ("mythos", 10), ("opus", 5), ("sonnet", 3), ("haiku", 1)]
        where model.contains(family) {
            return price
        }
        return unknownPrice
    }

    /// The weight of `usage` on `model`, in units that only mean something compared with each other.
    public static func units(_ usage: TokenUsage, model: String?) -> Double {
        let tokens =
            Double(usage.input) + Double(usage.output) * 5 + Double(usage.cacheCreation) * 1.25
            + Double(usage.cacheRead) * 0.1
        return tokens * inputPrice(model: model) / 1_000_000
    }
}
