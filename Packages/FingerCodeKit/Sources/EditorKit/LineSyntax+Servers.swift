import Foundation

/// Apache, nginx and Caddy configuration, and Browserslist queries.
extension LineTokenScanner {
    // MARK: Apache (.htaccess, httpd.conf)

    /// `# comment`, `<IfModule mod_rewrite.c>`, `Directive arguments`, with `%{SERVER_VARS}`, `$1`, quoted
    /// strings and `[L,R=301]` flags. A `#` counts as a comment only at the start of a line.
    mutating func apache() {
        if lineComment([0x23]) { return }
        guard !atEnd else { return }
        if current == 0x3C {  // <Section args> or </Section>
            let start = position
            position += 1
            if current == 0x2F { position += 1 }
            add(start, position, "punctuation")
            let name = word(stoppingAt: [0x3E])
            add(name.start, name.end, "tag")
            apacheArguments(until: 0x3E)
            if current == 0x3E {
                add(position, position + 1, "punctuation")
                position += 1
            }
            return
        }
        let directive = word()
        add(directive.start, directive.end, "keyword")
        apacheArguments(until: nil)
    }

    private mutating func apacheArguments(until stop: unichar?) {
        while !atEnd {
            skipSpaces()
            guard let c = current, c != stop else { return }
            if c == 0x22 || c == 0x27 {
                quoted()
            } else if c == 0x25, char(position + 1) == 0x7B {  // %{VAR}
                let start = position
                while let d = current, d != 0x7D { position += 1 }
                position = min(position + 1, length)
                add(start, position, "variable.reference")
            } else if c == 0x24 || c == 0x25, let next = char(position + 1), Self.isDigit(next) {  // $1, %1
                add(position, position + 2, "variable.reference")
                position += 2
            } else if c == 0x5B, stop == nil, isFlagList() {  // [L,R=301,NC]
                let start = position
                while let d = current, d != 0x5D { position += 1 }
                position = min(position + 1, length)
                add(start, position, "attribute")
            } else {
                let start = position
                while let d = current, !Self.isSpace(d), d != stop, d != 0x22,
                    !(d == 0x25 && char(position + 1) == 0x7B), !((d == 0x24 || d == 0x25) && position > start)
                {
                    position += 1
                }
                if position == start { position += 1 }
                value(start, position, fallback: nil)
            }
        }
    }

    /// Whether the `[` at `position` opens a flag list closed on this line by `]` with nothing but spaces after.
    private func isFlagList() -> Bool {
        var offset = position + 1
        while let c = char(offset), c != 0x5D { offset += 1 }
        guard char(offset) == 0x5D else { return false }
        offset += 1
        while let c = char(offset) {
            if !Self.isSpace(c) { return false }
            offset += 1
        }
        return true
    }

    // MARK: nginx

    /// `directive arguments;` and `block {`, several per line, with `$variables`, strings and `# comments`.
    mutating func nginx() {
        var startsStatement = true
        while !atEnd {
            skipSpaces()
            guard let c = current else { return }
            switch c {
            case 0x23:
                commentToEnd()
            case 0x7B, 0x7D, 0x3B:  // { } ;
                add(position, position + 1, "punctuation")
                position += 1
                startsStatement = true
            case 0x22, 0x27:
                quoted()
                startsStatement = false
            case 0x24:  // $variable or ${variable}
                let start = position
                position += 1
                if current == 0x7B {
                    while let d = current, d != 0x7D { position += 1 }
                    position = min(position + 1, length)
                } else {
                    while let d = current, Self.isWord(d) { position += 1 }
                }
                add(start, position, "variable.reference")
                startsStatement = false
            default:
                let start = position
                while let d = current, !Self.isSpace(d), d != 0x3B, d != 0x7B, d != 0x7D, d != 0x24 { position += 1 }
                if position == start { position += 1 }
                if startsStatement {
                    add(start, position, "keyword")
                } else if let first = char(start), Self.isDigit(first),
                    text(start, position).allSatisfy({
                        $0.isNumber || "kKmMgGsShHdDwWyY.".contains($0)
                    })
                {
                    add(start, position, "number")
                } else {
                    value(start, position, fallback: nil)
                }
                startsStatement = false
            }
        }
    }

    // MARK: Browserslist

    /// Queries such as `> 0.5%, last 2 versions, not dead`, and `[production]` sections.
    mutating func browserslist() {
        if lineComment([0x23]) { return }
        if current == 0x5B {
            let start = position
            while let d = current, d != 0x5D { position += 1 }
            position = min(position + 1, length)
            add(start, position, "type")
            return
        }
        let keywords: Set<String> = [
            "not", "and", "or", "last", "versions", "version", "major", "dead", "defaults", "since", "unreleased",
            "extends", "maintained", "node", "supports", "cover", "fully", "partially",
        ]
        while !atEnd {
            skipSpaces()
            guard let c = current else { return }
            if c == 0x23 { return commentToEnd() }
            let start = position
            while let d = current, !Self.isSpace(d), d != 0x2C { position += 1 }
            if position == start {
                add(position, position + 1, "punctuation")
                position += 1
                continue
            }
            let word = text(start, position)
            if keywords.contains(word.lowercased()) {
                add(start, position, "keyword")
            } else if let first = word.unicodeScalars.first, CharacterSet.decimalDigits.contains(first) {
                add(start, position, "number")
            } else if word.hasPrefix(">") || word.hasPrefix("<") {
                add(start, position, "operator")
            }
        }
    }
}
