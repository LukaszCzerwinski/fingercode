import Foundation

/// The line-editing commands as pure functions from text and selections to one `TextEdit`.
/// They return nil when there is nothing to do. Selections may be unsorted and may overlap.
enum EditCommands {
    // MARK: Mapping selections through replacements

    /// Where `offset` ends up after sorted `replacements`. An insertion exactly at the offset pushes it right,
    /// unless `stickLeft` is set (used for the start of a selection, so it grows to include the inserted text).
    static func mapOffset(_ offset: Int, through replacements: [Replacement], stickLeft: Bool) -> Int {
        var delta = 0
        for replacement in replacements {
            let location = replacement.range.location
            if offset < location { break }
            if replacement.range.length == 0 {
                if offset == location && stickLeft { break }
                delta += replacement.length
            } else if offset >= replacement.range.upperBound {
                delta += replacement.length - replacement.range.length
            } else {
                return location + delta + min(offset - location, replacement.length)
            }
        }
        return offset + delta
    }

    static func map(_ selection: NSRange, through replacements: [Replacement]) -> NSRange {
        if selection.length == 0 {
            return NSRange(location: mapOffset(selection.location, through: replacements, stickLeft: false), length: 0)
        }
        let start = mapOffset(selection.location, through: replacements, stickLeft: true)
        let end = mapOffset(selection.upperBound, through: replacements, stickLeft: false)
        return NSRange(location: start, length: max(end - start, 0))
    }

    static func compose(
        _ replacements: [Replacement], in text: NSString, mapping selections: [NSRange]
    ) -> TextEdit? {
        TextEdit.composing(replacements, in: text, selections: selections.map { map($0, through: replacements) })
    }

    // MARK: Toggle line comment

    /// Comments the touched lines, or uncomments them when every non-blank one is already commented.
    /// Each run of lines is decided on its own. Blank lines are left alone unless nothing else is selected.
    static func toggleLineComment(in text: NSString, selections: [NSRange], prefix: String) -> TextEdit? {
        guard !prefix.isEmpty else { return nil }
        let scanner = LineScanner(text: text)
        let selections = normalizedSelections(selections, length: text.length)
        var replacements: [Replacement] = []
        for block in scanner.blocks(for: selections, mergingAdjacent: false) {
            replacements += commentReplacements(for: scanner.lines(in: block), scanner: scanner, prefix: prefix)
        }
        return compose(replacements, in: text, mapping: selections)
    }

    private static func commentReplacements(
        for lines: [LineSpan], scanner: LineScanner, prefix: String
    ) -> [Replacement] {
        let text = scanner.text
        let prefixLength = (prefix as NSString).length
        let indented = lines.map { (line: $0, indentEnd: scanner.indentEnd(of: $0)) }
        let content = indented.filter { $0.indentEnd < $0.line.contentEnd }

        let isCommented = content.allSatisfy { target in
            target.indentEnd + prefixLength <= target.line.contentEnd
                && text.substring(with: NSRange(location: target.indentEnd, length: prefixLength)) == prefix
        }
        if !content.isEmpty, isCommented {
            // Remove the token and the one space that commenting adds after it.
            return content.map { target in
                let after = target.indentEnd + prefixLength
                let hasSpace = after < target.line.contentEnd && text.character(at: after) == 0x20
                return Replacement(
                    NSRange(location: target.indentEnd, length: prefixLength + (hasSpace ? 1 : 0)), "")
            }
        }

        // Insert at the indentation all lines share, so the tokens line up in one column.
        let targets = content.isEmpty ? indented : content
        guard let first = targets.first else { return [] }
        var column = targets.map { $0.indentEnd - $0.line.start }.min() ?? 0
        for target in targets.dropFirst() {
            var shared = 0
            while shared < column,
                text.character(at: first.line.start + shared) == text.character(at: target.line.start + shared)
            {
                shared += 1
            }
            column = shared
        }
        return targets.map { Replacement(NSRange(location: $0.line.start + column, length: 0), prefix + " ") }
    }

    // MARK: Move lines

    private struct LineMove {
        let block: LineSpan
        let replacement: Replacement
        /// How far offsets inside the block move.
        let shift: Int
        /// Where an offset just past the block (the start of the following line) ends up.
        let trailing: Int

        func map(_ selection: NSRange) -> NSRange {
            func position(_ offset: Int) -> Int { offset <= block.contentEnd ? offset + shift : trailing }
            let start = position(selection.location)
            return NSRange(location: start, length: max(position(selection.upperBound) - start, 0))
        }
    }

    /// Swaps each run of touched lines with the line above or below it. Does nothing at all when any run is
    /// already at that end of the document. The run's last line and the line it passes exchange terminators, so
    /// a final line without a newline stays without one.
    static func moveLines(in text: NSString, selections: [NSRange], up: Bool) -> TextEdit? {
        let scanner = LineScanner(text: text)
        let selections = normalizedSelections(selections, length: text.length)
        var replacements: [Replacement] = []
        var moved: [NSRange] = []
        for block in scanner.blocks(for: selections, mergingAdjacent: true) {
            guard let move = up ? moveUp(block, scanner: scanner) : moveDown(block, scanner: scanner) else {
                return nil
            }
            replacements.append(move.replacement)
            for selection in selections
            where block.start <= selection.location && selection.location <= block.contentEnd {
                moved.append(move.map(selection))
            }
        }
        return TextEdit.composing(replacements, in: text, selections: moved)
    }

    private static func moveUp(_ block: LineSpan, scanner: LineScanner) -> LineMove? {
        guard block.start > 0 else { return nil }
        let above = scanner.line(at: block.start - 1)
        let body = scanner.substring(block.start, block.contentEnd)
        let separator = scanner.substring(above.contentEnd, block.start)
        let pieces = [body, separator, scanner.substring(above.start, above.contentEnd)]
        guard !TextEdit.fusesLineBreak(joining: pieces) else { return nil }
        let string = pieces.joined()
        return LineMove(
            block: block,
            replacement: Replacement(NSRange(location: above.start, length: block.contentEnd - above.start), string),
            shift: above.start - block.start,
            trailing: above.start + (block.contentEnd - block.start) + (block.start - above.contentEnd))
    }

    private static func moveDown(_ block: LineSpan, scanner: LineScanner) -> LineMove? {
        guard block.end > block.contentEnd else { return nil }
        let below = scanner.line(at: block.end)
        let body = scanner.substring(block.start, block.contentEnd)
        let separator = scanner.substring(block.contentEnd, block.end)
        let pieces = [scanner.substring(below.start, below.contentEnd), separator, body]
        guard !TextEdit.fusesLineBreak(joining: pieces) else { return nil }
        let string = pieces.joined()
        return LineMove(
            block: block,
            replacement: Replacement(NSRange(location: block.start, length: below.contentEnd - block.start), string),
            shift: (below.contentEnd - below.start) + (block.end - block.contentEnd),
            trailing: below.end)
    }

    // MARK: Duplicate lines

    /// Inserts a copy of each run of touched lines below it and moves the selections onto the copies.
    static func duplicateLines(in text: NSString, selections: [NSRange]) -> TextEdit? {
        let scanner = LineScanner(text: text)
        let selections = normalizedSelections(selections, length: text.length)
        let blocks = scanner.blocks(for: selections, mergingAdjacent: false)
        let ending = scanner.lineEnding
        let replacements = blocks.map { block in
            let body = scanner.substring(block.start, block.contentEnd)
            let separator = scanner.lineEnding(
                preferred: block.end > block.contentEnd ? scanner.substring(block.contentEnd, block.end) : ending,
                before: scanner.character(at: block.contentEnd - 1),
                after: body.isEmpty ? scanner.character(at: block.contentEnd) : body.utf16.first)
            return Replacement(NSRange(location: block.contentEnd, length: 0), separator + body)
        }
        let shifted = selections.map { selection in
            var delta = 0
            for (block, replacement) in zip(blocks, replacements) where block.start <= selection.location {
                delta += replacement.length
            }
            return NSRange(location: selection.location + delta, length: selection.length)
        }
        return TextEdit.composing(replacements, in: text, selections: shifted)
    }
}
