import Foundation

/// Splits Markdown into the blocks the conversation view draws itself: fenced code gets its own view with
/// actions, everything else is handed to the system's inline Markdown rendering one block at a time.
public enum MarkdownBlock: Equatable, Sendable {
    case paragraph(String)
    case heading(level: Int, text: String)
    /// `marker` is the bullet or number as written, e.g. "-" or "3.".
    case listItem(marker: String, indent: Int, text: String)
    case quote(String)
    case code(language: String?, text: String)
    case rule
    /// A pipe table. Every row has as many cells as the header.
    case table(header: [String], rows: [[String]])
    /// An image on a line of its own: `![alt](source)`.
    case image(alt: String, source: String)

    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        var parser = Parser(
            lines: markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init))
        return parser.run()
    }

    /// Walks the lines once, keeping the paragraph and the code fence that are still open.
    private struct Parser {
        let lines: [String]
        var index = 0
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var fence: (marker: String, language: String?, lines: [String])?

        init(lines: [String]) { self.lines = lines }

        mutating func run() -> [MarkdownBlock] {
            // Front matter at the very top of a document is metadata, shown as the YAML it is.
            if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
                blocks.append(.code(language: "yaml", text: lines[1..<end].joined(separator: "\n")))
                index = end + 1
            }
            while index < lines.count {
                let line = lines[index]
                index += 1
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !continueFence(line, trimmed), !openFence(trimmed) { add(line, trimmed) }
            }
            // An unclosed fence (a reply cut off mid-block) is still code.
            if let open = fence {
                blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n")))
            }
            flushParagraph()
            return blocks
        }

        private mutating func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph = []
        }

        /// Inside a fence every line is code, until the line that closes it.
        private mutating func continueFence(_ line: String, _ trimmed: String) -> Bool {
            guard let open = fence else { return false }
            if trimmed.hasPrefix(open.marker), trimmed.allSatisfy({ $0 == open.marker.first }) {
                blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n")))
                fence = nil
            } else {
                fence?.lines.append(line)
            }
            return true
        }

        private mutating func openFence(_ trimmed: String) -> Bool {
            guard let marker = MarkdownBlock.fenceMarker(trimmed) else { return false }
            flushParagraph()
            let language = trimmed.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
            fence = (marker, language.isEmpty ? nil : language.components(separatedBy: " ").first, [])
            return true
        }

        private mutating func add(_ line: String, _ trimmed: String) {
            if trimmed.isEmpty {
                flushParagraph()
            } else if index < lines.count, let header = MarkdownBlock.table(header: trimmed, separator: lines[index]) {
                flushParagraph()
                index += 1
                var rows: [[String]] = []
                while index < lines.count, lines[index].contains("|"),
                    !lines[index].trimmingCharacters(in: .whitespaces).isEmpty
                {
                    rows.append(MarkdownBlock.fit(MarkdownBlock.cells(of: lines[index]), to: header.count))
                    index += 1
                }
                blocks.append(.table(header: header, rows: rows))
            } else if let block = MarkdownBlock.image(trimmed) ?? MarkdownBlock.heading(trimmed)
                ?? (MarkdownBlock.isRule(trimmed) ? .rule : nil) ?? MarkdownBlock.listItem(line)
            {
                flushParagraph()
                blocks.append(block)
            } else if trimmed.hasPrefix(">") {
                flushParagraph()
                MarkdownBlock.appendQuote(trimmed.dropFirst().trimmingCharacters(in: .whitespaces), to: &blocks)
            } else {
                paragraph.append(trimmed)
            }
        }
    }

    /// The header cells, when `separator` is the `|---|:--:|` line that makes the two a table.
    private static func table(header: String, separator: String) -> [String]? {
        guard header.contains("|") else { return nil }
        let marks = cells(of: separator)
        let isSeparator =
            !marks.isEmpty
            && marks.allSatisfy { cell in
                cell.contains("-") && cell.allSatisfy { $0 == "-" || $0 == ":" }
            }
        let cells = cells(of: header)
        return isSeparator && cells.count == marks.count ? cells : nil
    }

    private static func cells(of line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|"), !text.hasSuffix("\\|") { text.removeLast() }
        // A pipe written as `\|` belongs to its cell.
        let marked = text.replacingOccurrences(of: "\\|", with: "\u{0}")
        return marked.split(separator: "|", omittingEmptySubsequences: false).map {
            $0.replacingOccurrences(of: "\u{0}", with: "|").trimmingCharacters(in: .whitespaces)
        }
    }

    private static func fit(_ cells: [String], to count: Int) -> [String] {
        Array((cells + Array(repeating: "", count: max(0, count - cells.count))).prefix(count))
    }

    private static func image(_ trimmed: String) -> MarkdownBlock? {
        guard trimmed.hasPrefix("!["), trimmed.hasSuffix(")"), let middle = trimmed.range(of: "](") else { return nil }
        let alt = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<middle.lowerBound])
        var source = String(trimmed[middle.upperBound...].dropLast())
        guard !alt.contains("]"), !source.contains(")") else { return nil }
        // `![alt](path "title")`: the title is not part of the source.
        if let space = source.firstIndex(of: " ") { source = String(source[..<space]) }
        return source.isEmpty ? nil : .image(alt: alt, source: source)
    }

    /// Consecutive quoted lines form one quote.
    private static func appendQuote(_ text: String, to blocks: inout [MarkdownBlock]) {
        if case .quote(let previous) = blocks.last {
            blocks[blocks.count - 1] = .quote(previous + "\n" + text)
        } else {
            blocks.append(.quote(text))
        }
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let marks = trimmed.filter { $0 != " " }
        guard marks.count >= 3, let first = marks.first, first == "-" || first == "*" else { return false }
        return marks.allSatisfy { $0 == first }
    }

    private static func fenceMarker(_ trimmed: String) -> String? {
        for character in ["`", "~"] {
            let run = trimmed.prefix { String($0) == character }
            if run.count >= 3 { return String(run) }
        }
        return nil
    }

    private static func heading(_ trimmed: String) -> MarkdownBlock? {
        let hashes = trimmed.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count), trimmed.dropFirst(hashes.count).first == " " else { return nil }
        return .heading(
            level: hashes.count, text: trimmed.dropFirst(hashes.count).trimmingCharacters(in: .whitespaces))
    }

    private static func listItem(_ line: String) -> MarkdownBlock? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let body = line.drop { $0 == " " || $0 == "\t" }
        if let first = body.first, "-*+".contains(first), body.dropFirst().first == " " {
            let text = body.dropFirst(2).trimmingCharacters(in: .whitespaces)
            // Task list items carry their box as the marker.
            for (box, marker) in [("[ ] ", "☐"), ("[x] ", "☑"), ("[X] ", "☑")] where text.hasPrefix(box) {
                return .listItem(marker: marker, indent: indent, text: String(text.dropFirst(box.count)))
            }
            return .listItem(marker: "•", indent: indent, text: text)
        }
        let digits = body.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 4 {
            let rest = body.dropFirst(digits.count)
            if let separator = rest.first, separator == "." || separator == ")", rest.dropFirst().first == " " {
                return .listItem(
                    marker: digits + ".", indent: indent, text: rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }
}
