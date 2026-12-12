import Foundation

/// A problem a language server reports in a file.
public struct Diagnostic: Sendable, Equatable, Identifiable {
    public enum Severity: Int, Sendable, Comparable {
        case error = 1
        case warning = 2
        case information = 3
        case hint = 4

        public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }

        /// The name Claude Code's IDE protocol uses.
        public var protocolName: String {
            switch self {
            case .error: "Error"
            case .warning: "Warning"
            case .information: "Information"
            case .hint: "Hint"
            }
        }
    }

    /// A place in a document: 0-based line, and character in UTF-16 units.
    public struct Position: Sendable, Equatable {
        public var line: Int
        public var character: Int

        public init(line: Int, character: Int) {
            self.line = line
            self.character = character
        }
    }

    public let id = UUID()
    public var message: String
    public var severity: Severity
    public var start: Position
    public var end: Position
    /// Who reports it, for example "sourcekitd".
    public var source: String?
    public var code: String?

    public init(
        message: String, severity: Severity, start: Position, end: Position, source: String? = nil, code: String? = nil
    ) {
        self.message = message
        self.severity = severity
        self.start = start
        self.end = end
        self.source = source
        self.code = code
    }

    public static func == (lhs: Diagnostic, rhs: Diagnostic) -> Bool {
        lhs.message == rhs.message && lhs.severity == rhs.severity && lhs.start == rhs.start && lhs.end == rhs.end
            && lhs.source == rhs.source && lhs.code == rhs.code
    }

    /// Reads one entry of a `textDocument/publishDiagnostics` notification.
    init?(json: [String: Any]) {
        guard let message = json["message"] as? String, let range = json["range"] as? [String: Any],
            let start = Self.position(range["start"]), let end = Self.position(range["end"])
        else { return nil }
        let code: String? =
            if let text = json["code"] as? String { text } else { (json["code"] as? Int).map(String.init) }
        self.init(
            message: message, severity: Severity(rawValue: json["severity"] as? Int ?? 1) ?? .error, start: start,
            end: end, source: json["source"] as? String, code: code)
    }

    private static func position(_ value: Any?) -> Position? {
        guard let object = value as? [String: Any], let line = object["line"] as? Int,
            let character = object["character"] as? Int
        else { return nil }
        return Position(line: line, character: character)
    }
}
