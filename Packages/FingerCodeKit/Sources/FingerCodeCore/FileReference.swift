import Foundation

/// A file named in running text: `src/app.ts`, `src/app.ts:42` or `src/app.ts:42:7`.
public struct FileReference: Sendable, Equatable {
    public var path: String
    public var line: Int?
    public var column: Int?

    static let scheme = "fingercode-open"

    /// Reads a reference out of a piece of inline code. Only text that looks like a path counts: no
    /// spaces, and either a folder separator or a file extension.
    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.count < 1024, !text.contains(where: { $0.isWhitespace || $0.isNewline }),
            !text.contains("://")
        else { return nil }
        var parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        var numbers: [Int] = []
        while parts.count > 1, numbers.count < 2, let number = Int(parts[parts.count - 1]), number > 0 {
            numbers.insert(number, at: 0)
            parts.removeLast()
        }
        let path = parts.joined(separator: ":")
        let name = (path as NSString).lastPathComponent
        let hasExtension = name.dropFirst().contains(".") && !name.hasSuffix(".")
        guard !path.isEmpty, path.contains("/") || hasExtension, name.contains(where: \.isLetter) else { return nil }
        self.path = path
        line = numbers.first
        column = numbers.count > 1 ? numbers[1] : nil
    }

    /// The file this points at: as written when absolute, else under `root`.
    public func url(relativeTo root: URL) -> URL {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        if path.hasPrefix("~/") { return URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
        return root.appendingPathComponent(path)
    }

    /// A link that carries a file and a position, for text views to hand back when clicked.
    public static func link(to file: URL, line: Int?, column: Int?) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.path = file.path
        components.queryItems = [
            line.map { URLQueryItem(name: "line", value: "\($0)") },
            column.map { URLQueryItem(name: "column", value: "\($0)") },
        ].compactMap { $0 }
        return components.url
    }

    /// Reads back a link made by `link(to:line:column:)`.
    public static func target(of link: URL) -> (file: URL, line: Int?, column: Int?)? {
        guard link.scheme == scheme, let components = URLComponents(url: link, resolvingAgainstBaseURL: false)
        else { return nil }
        func number(_ name: String) -> Int? {
            components.queryItems?.first { $0.name == name }?.value.flatMap(Int.init)
        }
        return (URL(fileURLWithPath: components.path), number("line"), number("column"))
    }
}
