import Foundation

/// A choice Claude Code is showing in its terminal interface and nowhere else: whether to trust a
/// folder, to accept a mode, to approve an MCP server, how to sign in. No hook fires for these, so the
/// dialog is read off the terminal's screen: a list of options, one of them marked as selected, with
/// the text above it. Choosing one is done with the keys a person would press.
public struct TerminalDialog: Equatable, Sendable {
    public struct Option: Equatable, Sendable, Identifiable {
        public let id: Int
        public var label: String
        /// Lines printed under the label, further in.
        public var detail: String
        public var isSelected: Bool
    }

    /// What is asked, as the lines above the options.
    public var text: [String]
    public var options: [Option]
    /// The line under the options that says which keys do what, if there is one.
    public var hint: String?

    /// Whether the dialog says Esc dismisses it.
    public var canCancel: Bool { hint?.lowercased().contains("esc") ?? false }

    private static let markers: Set<Character> = ["❯", "›", ">", "▶", "→"]
    private static let frame = Set("│┃║╭╮╰╯┌┐└┘─━═╌┄ \t")

    /// Reads a dialog from the screen's rows, top to bottom; nil when the screen shows none.
    public init?(screen: [String]) {
        let rows = screen.map(Self.unframed)
        // The lowest marked row: a dialog is drawn at the foot of what is on screen.
        guard let marked = rows.indices.last(where: { Self.entry(rows[$0])?.isMarked == true }),
            let selected = Self.entry(rows[marked])
        else { return nil }
        var first = marked
        while first > 0, let above = Self.entry(rows[first - 1]), !above.isMarked, above.column == selected.column {
            first -= 1
        }
        var found: [Option] = []
        var row = first
        while row < rows.count, let entry = Self.entry(rows[row]) {
            if entry.column == selected.column, row == marked || !entry.isMarked {
                found.append(Option(id: found.count, label: entry.label, detail: "", isSelected: row == marked))
            } else if entry.column > selected.column, !entry.isMarked, !found.isEmpty {
                let last = found.count - 1
                found[last].detail += (found[last].detail.isEmpty ? "" : " ") + entry.label
            } else {
                break
            }
            row += 1
        }
        guard found.count >= 2 else { return nil }
        options = found
        text = Self.text(above: first, in: rows)
        hint = rows[row...].prefix(3).map { $0.trimmingCharacters(in: .whitespaces) }.first {
            let lowered = $0.lowercased()
            return lowered.contains("enter") || lowered.contains("esc")
        }
    }

    /// The keys that move the selection to an option and confirm it.
    public func keys(choosing id: Int) -> [String] {
        guard let from = options.firstIndex(where: \.isSelected), options.indices.contains(id) else { return [] }
        let step = id > from ? "\u{1B}[B" : "\u{1B}[A"
        return Array(repeating: step, count: abs(id - from)) + ["\r"]
    }

    /// A row without the box it may be drawn in.
    private static func unframed(_ row: String) -> String {
        var text = Substring(row)
        while let last = text.last, last == " " || last == "│" || last == "┃" || last == "║" { text.removeLast() }
        if let start = text.firstIndex(where: { $0 != " " }), "│┃║".contains(text[start]) {
            text.replaceSubrange(start...start, with: " ")
        }
        return String(text)
    }

    private static func isBlank(_ row: String) -> Bool { row.allSatisfy(frame.contains) }

    /// A row read as an entry of a list: where its text starts, and whether the selection mark is on it.
    private static func entry(_ row: String) -> (label: String, column: Int, isMarked: Bool)? {
        guard !isBlank(row) else { return nil }
        var rest = Substring(row)
        var column = 0
        func skipSpaces() {
            while rest.first == " " {
                rest.removeFirst()
                column += 1
            }
        }
        skipSpaces()
        var isMarked = false
        if let mark = rest.first, markers.contains(mark), rest.dropFirst().first == " " {
            isMarked = true
            rest.removeFirst()
            column += 1
            skipSpaces()
        }
        // "2. Yes": the number is how the row is found, not part of what it says.
        let digits = rest.prefix(while: \.isNumber)
        let afterDigits = rest.dropFirst(digits.count)
        if !digits.isEmpty, digits.count <= 2, let dot = afterDigits.first, dot == "." || dot == ")",
            afterDigits.dropFirst().first == " "
        {
            rest = afterDigits.dropFirst()
            while rest.first == " " { rest.removeFirst() }
        }
        guard !rest.isEmpty else { return nil }
        return (String(rest), column, isMarked)
    }

    private static func text(above first: Int, in rows: [String]) -> [String] {
        var lines: [String] = []
        var blanks = 0
        var row = first - 1
        while row >= 0, lines.count < 14 {
            let line = rows[row].trimmingCharacters(in: .whitespaces)
            if isBlank(rows[row]) {
                // A rule ends the dialog; so do two empty rows once something was read.
                if line.contains(where: { "─━═".contains($0) }) || (blanks >= 1 && !lines.isEmpty) { break }
                blanks += 1
                if !lines.isEmpty { lines.insert("", at: 0) }
            } else {
                blanks = 0
                lines.insert(line, at: 0)
            }
            row -= 1
        }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        return lines
    }
}
