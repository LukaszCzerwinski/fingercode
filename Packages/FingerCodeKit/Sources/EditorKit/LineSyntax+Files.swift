import Foundation

/// Key-value files (INI, properties, `.env`), ignore lists, git attributes and diffs.
extension LineTokenScanner {
    // MARK: INI, EditorConfig, Git config

    /// `[section]`, `[remote "origin"]`, `key = value`, and comments starting with `;` or `#`.
    mutating func ini() {
        if lineComment([0x3B, 0x23]) { return }
        guard let c = current else { return }
        if c == 0x5B {
            let start = position
            while let d = current, d != 0x5D, d != 0x22 { position += 1 }
            add(start, position, "type")
            if current == 0x22 {
                quoted()
                let rest = position
                while let d = current, d != 0x5D { position += 1 }
                add(rest, position, "type")
            }
            if current == 0x5D {
                add(position, position + 1, "type")
                position += 1
            }
            return
        }
        keyValue(separators: [0x3D], allowsSpaceSeparator: false, inlineComments: [0x3B, 0x23])
    }

    // MARK: Java properties, Procfile

    /// `key = value`, `key: value` or `key value`; comments start with `#` or `!`.
    mutating func properties() {
        if lineComment([0x23, 0x21]) { return }
        keyValue(separators: [0x3D, 0x3A], allowsSpaceSeparator: true, inlineComments: [])
    }

    /// A key, a separator and a value: the key as a property, the value as a string or literal.
    private mutating func keyValue(separators: Set<unichar>, allowsSpaceSeparator: Bool, inlineComments: Set<unichar>) {
        guard !atEnd else { return }
        let keyStart = position
        var keyEnd = position
        while let c = current, !separators.contains(c) {
            if c == 0x5C { position += 1 }  // an escaped separator belongs to the key
            position += 1
            if !Self.isSpace(c) { keyEnd = min(position, length) } else if allowsSpaceSeparator { break }
        }
        position = min(position, length)
        add(keyStart, keyEnd, "property")
        skipSpaces()
        if let c = current, separators.contains(c) {
            add(position, position + 1, "operator")
            position += 1
        }
        skipSpaces()
        guard !atEnd else { return }
        if current == 0x22 || current == 0x27 {
            quoted()
            skipSpaces()
            if let c = current, inlineComments.contains(c) { commentToEnd() }
            return
        }
        let start = position
        var end = length
        if !inlineComments.isEmpty {
            // ` ; comment` or ` # comment` after a value, preceded by a space.
            var offset = position
            while let c = char(offset) {
                if inlineComments.contains(c), let before = char(offset - 1), Self.isSpace(before) {
                    end = offset
                    break
                }
                offset += 1
            }
        }
        var valueEnd = end
        while valueEnd > start, let c = char(valueEnd - 1), Self.isSpace(c) { valueEnd -= 1 }
        value(start, valueEnd, fallback: "string")
        position = end
        if !atEnd { commentToEnd() }
    }

    // MARK: .env

    /// `export KEY=value`, with quoted values, `${REFERENCES}` and comments.
    mutating func dotenv() {
        if lineComment([0x23]) { return }
        guard !atEnd else { return }
        if text(position, min(position + 7, length)) == "export " {
            add(position, position + 6, "keyword")
            position += 7
            skipSpaces()
        }
        let keyStart = position
        while let c = current, c != 0x3D, !Self.isSpace(c) { position += 1 }
        add(keyStart, position, "property")
        skipSpaces()
        guard current == 0x3D else { return }
        add(position, position + 1, "operator")
        position += 1
        skipSpaces()
        guard let c = current else { return }
        if c == 0x22 || c == 0x27 {
            let start = position
            quoted()
            if c == 0x22 { references(start, position, inString: true) }
            skipSpaces()
            if current == 0x23 { commentToEnd() }
            return
        }
        let start = position
        while let d = current, !(d == 0x23 && char(position - 1).map(Self.isSpace) == true) { position += 1 }
        var end = position
        while end > start, let d = char(end - 1), Self.isSpace(d) { end -= 1 }
        references(start, end, inString: false)
        if !atEnd { commentToEnd() }
    }

    /// Colours `$NAME` and `${NAME}` inside a value, the rest as a string.
    private mutating func references(_ start: Int, _ end: Int, inString: Bool) {
        var pieces: [LineSyntax.Token] = []
        var offset = start
        var plainStart = start
        while offset < end {
            if char(offset) == 0x24, let next = char(offset + 1), next == 0x7B || Self.isWordStart(next) {
                if offset > plainStart {
                    pieces.append(.init(NSRange(location: plainStart, length: offset - plainStart), "string"))
                }
                let refStart = offset
                offset += 1
                if next == 0x7B {
                    while offset < end, char(offset) != 0x7D { offset += 1 }
                    offset = min(offset + 1, end)
                } else {
                    while offset < end, let c = char(offset), Self.isWord(c) { offset += 1 }
                }
                pieces.append(.init(NSRange(location: refStart, length: offset - refStart), "variable.reference"))
                plainStart = offset
            } else {
                offset += 1
            }
        }
        if inString, pieces.isEmpty { return }  // the quoted string is already one token
        if inString {
            // Replace the single string token with its pieces.
            tokens.removeLast()
        }
        if end > plainStart { pieces.append(.init(NSRange(location: plainStart, length: end - plainStart), "string")) }
        tokens += pieces
    }

    // MARK: Ignore lists

    /// `# comment`, `!negated`, and the wildcards `*`, `?`, `[...]`.
    mutating func ignore() {
        guard let first = current else { return }
        if first == 0x23 { return commentToEnd() }
        if first == 0x21 {
            add(0, 1, "keyword")
            position = 1
        }
        globs(until: length)
    }

    private mutating func globs(until end: Int) {
        while position < end, let c = current {
            if c == 0x2A || c == 0x3F {
                let start = position
                while let d = current, position < end, d == 0x2A || d == 0x3F { position += 1 }
                add(start, position, "operator")
            } else if c == 0x5B {
                let start = position
                while let d = current, position < end, d != 0x5D { position += 1 }
                position = min(position + 1, end)
                add(start, position, "operator")
            } else if c == 0x5C {
                position += 2
            } else {
                position += 1
            }
        }
        position = min(position, length)
    }

    // MARK: .gitattributes

    /// A pattern, then attributes: `text`, `-diff`, `!eol`, `eol=lf`.
    mutating func gitattributes() {
        if lineComment([0x23]) { return }
        guard !atEnd else { return }
        let pattern = word()
        position = pattern.start
        globs(until: pattern.end)
        while !atEnd {
            skipSpaces()
            guard let c = current else { return }
            if c == 0x2D || c == 0x21 {
                add(position, position + 1, "operator")
                position += 1
            }
            let name = word(stoppingAt: [0x3D])
            add(name.start, name.end, "property")
            if current == 0x3D {
                add(position, position + 1, "operator")
                position += 1
                let value = word()
                add(value.start, value.end, "string")
            }
        }
    }

    // MARK: Diff

    /// Added and removed lines, hunk headers and file headers.
    mutating func diff() {
        guard let first = current else { return }
        let whole = text(0, min(length, 4))
        if whole.hasPrefix("+++") || whole.hasPrefix("---") || whole.hasPrefix("diff") || whole.hasPrefix("inde") {
            add(0, length, "keyword")
        } else if whole.hasPrefix("@@") {
            var end = 2
            while end + 1 < length, !(char(end) == 0x40 && char(end + 1) == 0x40) { end += 1 }
            end = min(end + 2, length)
            add(0, end, "function")
        } else if first == 0x2B {
            add(0, length, "diff.plus")
        } else if first == 0x2D {
            add(0, length, "diff.minus")
        }
        position = length
    }
}
