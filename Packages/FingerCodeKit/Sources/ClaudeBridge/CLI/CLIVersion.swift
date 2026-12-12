import Foundation

/// A Claude Code version such as 2.1.341, comparable part by part.
public struct CLIVersion: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public let parts: [Int]

    /// The oldest Claude Code the bridge works with: the first with exec-form background hooks,
    /// `claude agents --json` and terminal status reports. See `docs/adr/0003`.
    public static let minimum = CLIVersion(parts: [2, 1, 295])

    public init(parts: [Int]) { self.parts = parts }

    /// Reads the first dotted number of `text` ("2.1.341", "2.1.341 (Claude Code)").
    public init?(_ text: String) {
        guard let match = text.firstMatch(of: /\d+(\.\d+)+/) else { return nil }
        parts = match.0.split(separator: ".").compactMap { Int($0) }
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    public static func < (lhs: CLIVersion, rhs: CLIVersion) -> Bool {
        // A missing part counts as zero, so 2.1 equals 2.1.0.
        for index in 0..<max(lhs.parts.count, rhs.parts.count) {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    public static func == (lhs: CLIVersion, rhs: CLIVersion) -> Bool { !(lhs < rhs) && !(rhs < lhs) }

    public func hash(into hasher: inout Hasher) {
        var significant = parts
        while significant.last == 0 { significant.removeLast() }
        hasher.combine(significant)
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let version = CLIVersion(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: text))
        }
        self = version
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
