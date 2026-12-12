import Foundation

/// Colours for configuration formats that have no tree-sitter grammar worth shipping and are read one line at
/// a time: Apache's `.htaccess`, nginx and Caddy, INI and its relatives (TOML included), Java properties,
/// `.env`, ignore lists, git attributes, Browserslist and diffs. Each line is coloured on its own, so an edit
/// re-colours only its lines. Token names are the capture names of the tree-sitter themes, so the editor's
/// palette applies unchanged.
public enum LineSyntax: String, Sendable, CaseIterable {
    case apache, nginx, ini, properties, dotenv, ignore, gitattributes, browserslist, diff

    public struct Token: Equatable, Sendable {
        public let range: NSRange
        public let name: String

        public init(_ range: NSRange, _ name: String) {
            self.range = range
            self.name = name
        }
    }

    /// The line syntax for an editor language id, or nil when the language has none.
    public init?(languageID: String) {
        switch languageID {
        case "apacheconf": self = .apache
        case "nginx", "caddyfile": self = .nginx
        case "ini", "editorconfig", "gitconfig", "toml": self = .ini
        case "properties", "procfile": self = .properties
        case "dotenv": self = .dotenv
        case "ignore": self = .ignore
        case "gitattributes": self = .gitattributes
        case "browserslist": self = .browserslist
        case "diff": self = .diff
        default: return nil
        }
    }

    /// The tokens of one line, without its terminator. Ranges are UTF-16 offsets into `line`, in order, and
    /// do not overlap.
    public func tokens(in line: NSString) -> [Token] {
        var scanner = LineTokenScanner(line)
        switch self {
        case .apache: scanner.apache()
        case .nginx: scanner.nginx()
        case .ini: scanner.ini()
        case .properties: scanner.properties()
        case .dotenv: scanner.dotenv()
        case .ignore: scanner.ignore()
        case .gitattributes: scanner.gitattributes()
        case .browserslist: scanner.browserslist()
        case .diff: scanner.diff()
        }
        return scanner.tokens
    }
}

/// Walks one line in UTF-16 units and collects tokens. The formats are in the `LineSyntax+…` files.
struct LineTokenScanner {
    let line: NSString
    let length: Int
    var position = 0
    var tokens: [LineSyntax.Token] = []

    init(_ line: NSString) {
        self.line = line
        length = line.length
    }

    // MARK: Basics

    var atEnd: Bool { position >= length }
    func char(_ offset: Int) -> unichar? { offset < length && offset >= 0 ? line.character(at: offset) : nil }
    var current: unichar? { char(position) }

    mutating func add(_ start: Int, _ end: Int, _ name: String) {
        guard end > start else { return }
        tokens.append(.init(NSRange(location: start, length: end - start), name))
    }

    mutating func skipSpaces() {
        while let c = current, c == 0x20 || c == 0x09 { position += 1 }
    }

    static func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 }
    static func isDigit(_ c: unichar) -> Bool { c >= 0x30 && c <= 0x39 }
    static func isWordStart(_ c: unichar) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F
    }
    static func isWord(_ c: unichar) -> Bool { isWordStart(c) || isDigit(c) }

    /// The rest of the line as a comment.
    mutating func commentToEnd() {
        add(position, length, "comment")
        position = length
    }

    /// A word of non-space characters, stopping also at any of `stops`.
    mutating func word(stoppingAt stops: Set<unichar> = []) -> (start: Int, end: Int) {
        let start = position
        while let c = current, !Self.isSpace(c), !stops.contains(c) { position += 1 }
        return (start, position)
    }

    func text(_ start: Int, _ end: Int) -> String {
        line.substring(with: NSRange(location: start, length: end - start))
    }

    /// A quoted string starting at `position`, to its closing quote (a backslash escapes) or the line's end.
    mutating func quoted() {
        guard let quote = current else { return }
        let start = position
        position += 1
        while let c = current {
            position += 1
            if c == 0x5C { position += 1 } else if c == quote { break }
        }
        position = min(position, length)
        add(start, position, "string")
    }

    /// Whether the line from `position` starts a comment with one of `markers`, after optional spaces.
    mutating func lineComment(_ markers: Set<unichar>) -> Bool {
        skipSpaces()
        guard let c = current, markers.contains(c) else { return false }
        commentToEnd()
        return true
    }

    static let booleans: Set<String> = ["on", "off", "true", "false", "yes", "no"]

    /// Colours a plain value: a number, a boolean, or otherwise `fallback` (nil leaves it in the text colour).
    mutating func value(_ start: Int, _ end: Int, fallback: String?) {
        let word = text(start, end)
        if Self.booleans.contains(word.lowercased()) {
            add(start, end, "boolean")
        } else if !word.isEmpty,
            word.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) || $0 == "." })
        {
            add(start, end, "number")
        } else if let fallback {
            add(start, end, fallback)
        }
    }
}
