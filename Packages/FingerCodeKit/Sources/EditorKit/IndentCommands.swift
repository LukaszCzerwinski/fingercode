import Foundation

/// Return, Tab and Shift-Tab.
extension EditCommands {
    private static let closers: [unichar: unichar] = [0x7B: 0x7D, 0x5B: 0x5D, 0x28: 0x29]  // { } [ ] ( )
    private static let colon: unichar = 0x3A

    // MARK: Return

    /// Replaces each selection with a line break followed by the current line's indentation; one level deeper
    /// after an opening bracket (or a trailing colon in Python). Between a bracket pair, the closing bracket
    /// goes onto its own line at the original indentation.
    static func insertNewline(
        in text: NSString, selections: [NSRange], style: IndentStyle, languageID: String?
    ) -> TextEdit? {
        let scanner = LineScanner(text: text)
        let preferred = scanner.lineEnding
        var replacements: [Replacement] = []
        var cursors: [NSRange] = []
        var delta = 0
        for selection in normalizedSelections(selections, length: text.length) {
            let line = scanner.line(at: selection.location)
            let indent = scanner.substring(line.start, min(scanner.indentEnd(of: line), selection.location))
            let ending = scanner.lineEnding(
                preferred: preferred, before: scanner.character(at: selection.location - 1),
                after: indent.isEmpty ? scanner.character(at: selection.upperBound) : nil)
            var string = ending + indent
            var caret = (string as NSString).length
            if let opener = characterBefore(selection.location, in: line, scanner: scanner) {
                let deeper = closers[opener] != nil || (opener == colon && languageID == "python")
                if deeper {
                    string += style.unit
                    caret = (string as NSString).length
                }
                if let closer = closers[opener], characterAfter(selection.upperBound, scanner: scanner) == closer {
                    string += ending + indent
                }
            }
            let replacement = Replacement(selection, string)
            replacements.append(replacement)
            cursors.append(NSRange(location: selection.location + delta + caret, length: 0))
            delta += replacement.length - selection.length
        }
        return TextEdit.composing(replacements, in: text, selections: cursors)
    }

    /// The last character before `offset` on its line that is not a space or tab.
    private static func characterBefore(_ offset: Int, in line: LineSpan, scanner: LineScanner) -> unichar? {
        var index = min(offset, line.contentEnd)
        while index > line.start {
            index -= 1
            let character = scanner.text.character(at: index)
            if !LineScanner.isBlank(character) { return character }
        }
        return nil
    }

    /// The first character from `offset` to the end of its line that is not a space or tab.
    private static func characterAfter(_ offset: Int, scanner: LineScanner) -> unichar? {
        let line = scanner.line(at: offset)
        var index = max(offset, line.start)
        while index < line.contentEnd {
            let character = scanner.text.character(at: index)
            if !LineScanner.isBlank(character) { return character }
            index += 1
        }
        return nil
    }

    // MARK: Tab

    /// Indents the touched lines when a selection spans several lines; otherwise replaces each selection with a
    /// tab, or with the spaces that reach the next indent stop.
    static func insertTab(in text: NSString, selections: [NSRange], style: IndentStyle) -> TextEdit? {
        let scanner = LineScanner(text: text)
        let selections = normalizedSelections(selections, length: text.length)
        let spansLines = selections.contains {
            $0.length > 0 && scanner.line(at: $0.location).start != scanner.line(at: $0.upperBound).start
        }
        if spansLines { return indentLines(in: text, selections: selections, style: style) }

        var replacements: [Replacement] = []
        var cursors: [NSRange] = []
        var delta = 0
        for selection in selections {
            var string = "\t"
            if case .spaces = style {
                let column = column(of: selection.location, scanner: scanner, tabWidth: style.width)
                string = String(repeating: " ", count: style.width - column % style.width)
            }
            let replacement = Replacement(selection, string)
            replacements.append(replacement)
            cursors.append(NSRange(location: selection.location + delta + replacement.length, length: 0))
            delta += replacement.length - selection.length
        }
        return TextEdit.composing(replacements, in: text, selections: cursors)
    }

    /// The display column of an offset, counting a tab up to the next stop and a surrogate pair once.
    private static func column(of offset: Int, scanner: LineScanner, tabWidth: Int) -> Int {
        let start = scanner.line(at: offset).start
        // Not worth walking a very long line for: any stop is as good as another there.
        guard offset - start <= 4096 else { return offset - start }
        var column = 0
        for index in start..<max(offset, start) {
            let character = scanner.text.character(at: index)
            if character == 0x09 {
                column = (column / tabWidth + 1) * tabWidth
            } else if !UTF16.isTrailSurrogate(character) {
                column += 1
            }
        }
        return column
    }

    // MARK: Indent and outdent lines

    /// Adds one indent level to every touched line that has content.
    static func indentLines(in text: NSString, selections: [NSRange], style: IndentStyle) -> TextEdit? {
        let scanner = LineScanner(text: text)
        let selections = normalizedSelections(selections, length: text.length)
        var replacements: [Replacement] = []
        for block in scanner.blocks(for: selections, mergingAdjacent: false) {
            for line in scanner.lines(in: block) where scanner.indentEnd(of: line) < line.contentEnd {
                replacements.append(Replacement(NSRange(location: line.start, length: 0), style.unit))
            }
        }
        return compose(replacements, in: text, mapping: selections)
    }

    /// Removes one indent level from every touched line: a leading tab, or up to `style.width` leading spaces.
    static func outdentLines(in text: NSString, selections: [NSRange], style: IndentStyle) -> TextEdit? {
        let scanner = LineScanner(text: text)
        let selections = normalizedSelections(selections, length: text.length)
        var replacements: [Replacement] = []
        for block in scanner.blocks(for: selections, mergingAdjacent: false) {
            for line in scanner.lines(in: block) {
                var count = 0
                if line.start < line.contentEnd, text.character(at: line.start) == 0x09 {
                    count = 1
                } else {
                    while count < style.width, line.start + count < line.contentEnd,
                        text.character(at: line.start + count) == 0x20
                    {
                        count += 1
                    }
                }
                if count > 0 { replacements.append(Replacement(NSRange(location: line.start, length: count), "")) }
            }
        }
        return compose(replacements, in: text, mapping: selections)
    }
}
