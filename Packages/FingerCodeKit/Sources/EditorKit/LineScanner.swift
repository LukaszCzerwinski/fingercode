import Foundation

/// How the Tab key indents.
public enum IndentStyle: Equatable, Sendable {
    case spaces(Int)
    case tab

    /// Columns one indent level occupies.
    public var width: Int {
        switch self {
        case .spaces(let count): min(max(count, 1), 16)
        case .tab: 4
        }
    }

    /// The text of one indent level.
    public var unit: String {
        switch self {
        case .spaces: String(repeating: " ", count: width)
        case .tab: "\t"
        }
    }
}

/// A line, or a run of whole lines: `start..<contentEnd` is the content and `contentEnd..<end` the terminator
/// of its last line (empty on the last line of the document). Offsets are UTF-16, as in `NSString`.
struct LineSpan: Equatable {
    var start: Int
    var contentEnd: Int
    var end: Int
}

/// One piece of an editing command: replace `range` with `string`.
struct Replacement {
    let range: NSRange
    let string: String
    let length: Int

    init(_ range: NSRange, _ string: String) {
        self.range = range
        self.string = string
        length = (string as NSString).length
    }
}

/// One replacement that turns the current text into the result of an editing command, and the selections to set
/// afterwards. Commands always produce a single replacement so that each is a single undo step.
struct TextEdit: Equatable {
    var range: NSRange
    var replacement: String
    var selections: [NSRange]

    /// Joins sorted, non-overlapping replacements into one edit covering all of them.
    ///
    /// With `keepingLineBreaks`, returns nil for an edit that would put a lone `\r` directly before a `\n`:
    /// the two would become one line break and silently join two lines. Only text that mixes old Mac line
    /// endings with others can get there; a line command then does nothing rather than damage the text.
    static func composing(
        _ replacements: [Replacement], in text: NSString, selections: [NSRange], keepingLineBreaks: Bool = true
    ) -> TextEdit? {
        guard let first = replacements.first, let last = replacements.last else { return nil }
        let span = NSRange(location: first.range.location, length: last.range.upperBound - first.range.location)
        if keepingLineBreaks, fusesLineBreak(replacements, in: text, span: span) { return nil }
        let result = NSMutableString()
        var cursor = span.location
        for replacement in replacements {
            let gap = NSRange(location: cursor, length: replacement.range.location - cursor)
            result.append(text.substring(with: gap))
            result.append(replacement.string)
            cursor = replacement.range.upperBound
        }
        return TextEdit(range: span, replacement: result as String, selections: selections)
    }
}

extension TextEdit {
    private static let lineFeed: unichar = 0x0A
    private static let carriageReturn: unichar = 0x0D

    /// Whether any two pieces that end up next to each other are a `\r` followed by a `\n`.
    private static func fusesLineBreak(_ replacements: [Replacement], in text: NSString, span: NSRange) -> Bool {
        var endsWithReturn = span.location > 0 && text.character(at: span.location - 1) == carriageReturn
        var cursor = span.location
        /// Takes the next non-empty piece by its first and last character; true when it fuses with the one before.
        func fuses(first: unichar, last: unichar) -> Bool {
            defer { endsWithReturn = last == carriageReturn }
            return endsWithReturn && first == lineFeed
        }
        for replacement in replacements {
            let gapEnd = replacement.range.location
            if gapEnd > cursor, fuses(first: text.character(at: cursor), last: text.character(at: gapEnd - 1)) {
                return true
            }
            let string = replacement.string as NSString
            if string.length > 0,
                fuses(first: string.character(at: 0), last: string.character(at: string.length - 1))
            {
                return true
            }
            cursor = replacement.range.upperBound
        }
        return span.upperBound < text.length && endsWithReturn && text.character(at: span.upperBound) == lineFeed
    }

    /// Whether joining these strings would turn a `\r` at the end of one and a `\n` at the start of the next
    /// into a single line break.
    static func fusesLineBreak(joining pieces: [String]) -> Bool {
        var endsWithReturn = false
        for piece in pieces.map({ $0 as NSString }) where piece.length > 0 {
            if endsWithReturn, piece.character(at: 0) == lineFeed { return true }
            endsWithReturn = piece.character(at: piece.length - 1) == carriageReturn
        }
        return false
    }
}

/// Finds lines in an `NSString`. Only `\n`, `\r\n` and `\r` end a line, matching the text view's own line table
/// (`NSString.lineRange(for:)` also breaks at U+2028 and friends, which the gutter does not count).
struct LineScanner {
    private static let breaks = CharacterSet(charactersIn: "\n\r")
    private static let lineFeed: unichar = 0x0A
    private static let carriageReturn: unichar = 0x0D

    let text: NSString

    /// Clamps an offset to the text and moves one that sits inside a CRLF pair to the front of the pair.
    func normalized(_ offset: Int) -> Int {
        let offset = min(max(offset, 0), text.length)
        if offset > 0, offset < text.length, text.character(at: offset - 1) == Self.carriageReturn,
            text.character(at: offset) == Self.lineFeed
        {
            return offset - 1
        }
        return offset
    }

    /// The line containing `offset`. An offset at a line's terminator belongs to that line.
    func line(at offset: Int) -> LineSpan {
        let offset = normalized(offset)
        let before = text.rangeOfCharacter(
            from: Self.breaks, options: .backwards, range: NSRange(location: 0, length: offset))
        let after = text.rangeOfCharacter(
            from: Self.breaks, range: NSRange(location: offset, length: text.length - offset))
        let contentEnd = after.location == NSNotFound ? text.length : after.location
        return LineSpan(
            start: before.location == NSNotFound ? 0 : before.location + 1, contentEnd: contentEnd,
            end: contentEnd + terminatorLength(at: contentEnd))
    }

    func terminatorLength(at index: Int) -> Int {
        guard index < text.length else { return 0 }
        let character = text.character(at: index)
        if character == Self.carriageReturn {
            return index + 1 < text.length && text.character(at: index + 1) == Self.lineFeed ? 2 : 1
        }
        return character == Self.lineFeed ? 1 : 0
    }

    /// The first offset in the line that is not a space or a tab; `contentEnd` for a blank line.
    func indentEnd(of line: LineSpan) -> Int {
        var index = line.start
        while index < line.contentEnd, Self.isBlank(text.character(at: index)) { index += 1 }
        return index
    }

    static func isBlank(_ character: unichar) -> Bool { character == 0x20 || character == 0x09 }

    func substring(_ start: Int, _ end: Int) -> String {
        text.substring(with: NSRange(location: start, length: max(end - start, 0)))
    }

    /// The line ending new lines should use: that of the first line, or `\n` in a single-line document.
    var lineEnding: String {
        let first = line(at: 0)
        return first.end > first.contentEnd ? substring(first.contentEnd, first.end) : "\n"
    }

    /// A line ending to insert between `before` (the character in front, if any) and `after` (the character
    /// behind): `preferred` unless it would fuse with a lone `\r` in front or a `\n` behind.
    func lineEnding(preferred: String, before: unichar?, after: unichar?) -> String {
        for candidate in [preferred, "\n", "\r\n", "\r"] {
            let fusesBefore = before == Self.carriageReturn && candidate.utf16.first == Self.lineFeed
            let fusesAfter = after == Self.lineFeed && candidate.utf16.last == Self.carriageReturn
            if !fusesBefore && !fusesAfter { return candidate }
        }
        return preferred
    }

    func character(at index: Int) -> unichar? {
        index >= 0 && index < text.length ? text.character(at: index) : nil
    }

    /// The whole lines a selection touches. A selection that ends at the very start of a line does not touch it.
    func block(for selection: NSRange) -> LineSpan {
        let first = line(at: selection.location)
        var last = min(selection.upperBound, text.length)
        if selection.length > 0, last > first.start, line(at: last).start == last { last -= 1 }
        let lastLine = line(at: last)
        return LineSpan(start: first.start, contentEnd: lastLine.contentEnd, end: lastLine.end)
    }

    /// The blocks of all selections, sorted, with blocks that share lines merged into one. Blocks that merely
    /// follow each other are merged too when `mergingAdjacent` is set.
    func blocks(for selections: [NSRange], mergingAdjacent: Bool) -> [LineSpan] {
        var result: [LineSpan] = []
        for block in selections.map(block(for:)).sorted(by: { $0.start < $1.start }) {
            guard let last = result.last else {
                result.append(block)
                continue
            }
            let overlaps = block.start < last.end || block.start == last.start
            if overlaps || (mergingAdjacent && block.start == last.end) {
                if block.end > last.end || block.contentEnd > last.contentEnd {
                    result[result.count - 1].contentEnd = block.contentEnd
                    result[result.count - 1].end = block.end
                }
            } else {
                result.append(block)
            }
        }
        return result
    }

    /// Every line of a block, in order.
    func lines(in block: LineSpan) -> [LineSpan] {
        var result: [LineSpan] = []
        var cursor = block.start
        while true {
            let line = line(at: cursor)
            result.append(line)
            if line.end >= block.end || line.end == line.contentEnd { break }
            cursor = line.end
        }
        return result
    }
}

/// Sorts selections, clamps them to the text and merges those that overlap, so commands can rely on order.
func normalizedSelections(_ selections: [NSRange], length: Int) -> [NSRange] {
    var result: [NSRange] = []
    let clamped = selections.map { selection -> NSRange in
        let location = min(max(selection.location, 0), length)
        return NSRange(location: location, length: min(max(selection.length, 0), length - location))
    }
    for selection in clamped.sorted(by: { ($0.location, $0.length) < ($1.location, $1.length) }) {
        if let last = result.last, selection.location < last.upperBound || selection.location == last.location {
            let end = max(last.upperBound, selection.upperBound)
            result[result.count - 1] = NSRange(location: last.location, length: end - last.location)
        } else {
            result.append(selection)
        }
    }
    return result.isEmpty ? [NSRange(location: 0, length: 0)] : result
}
