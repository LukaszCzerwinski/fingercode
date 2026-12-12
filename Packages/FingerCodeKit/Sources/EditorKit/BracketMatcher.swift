import Foundation

/// Finds the partner of a bracket next to the cursor.
@MainActor
enum BracketMatcher {
    /// How far from the cursor a partner is looked for, in UTF-16 units.
    static let scanLimit = 20_000

    struct Pair: Equatable {
        /// The bracket next to the cursor.
        let near: Int
        /// Its partner.
        let far: Int
    }

    /// Identifies the syntax node that owns the bracket token at an offset, or nil when the character there is
    /// not a bracket token of its own (it is inside a string or a comment, or there is no usable syntax tree).
    typealias TokenOwner = (_ offset: Int, _ character: unichar) -> UInt?

    private static let partners: [unichar: (partner: unichar, forward: Bool)] = [
        0x28: (0x29, true), 0x29: (0x28, false),  // ( )
        0x5B: (0x5D, true), 0x5D: (0x5B, false),  // [ ]
        0x7B: (0x7D, true), 0x7D: (0x7B, false),  // { }
    ]

    /// Looks at the character before the cursor, then the one after it. With a syntax tree, a bracket that is a
    /// real token is paired only with tokens of the same syntax node, which skips brackets in strings and
    /// comments. Anything else, and a token pairing that fails, falls back to counting brackets in plain text.
    static func match(in text: NSString, cursor: Int, tokenOwner: TokenOwner? = nil) -> Pair? {
        for offset in [cursor - 1, cursor] where offset >= 0 && offset < text.length {
            let character = text.character(at: offset)
            guard let (partner, forward) = partners[character] else { continue }
            let window = window(around: offset, forward: forward, length: text.length)
            var buffer = [unichar](repeating: 0, count: window.length)
            text.getCharacters(&buffer, range: window)

            func scan(accepting accepts: (Int) -> Bool) -> Int? {
                var depth = 0
                var index = forward ? 0 : buffer.count - 1
                while index >= 0 && index < buffer.count {
                    let candidate = buffer[index]
                    if (candidate == character || candidate == partner) && accepts(window.location + index) {
                        depth += candidate == character ? 1 : -1
                        if depth == 0 { return window.location + index }
                    }
                    index += forward ? 1 : -1
                }
                return nil
            }

            if let tokenOwner, let owner = tokenOwner(offset, character) {
                let found = scan { index in
                    tokenOwner(index, text.character(at: index)) == owner
                }
                if let found { return Pair(near: offset, far: found) }
            }
            if let found = scan(accepting: { _ in true }) { return Pair(near: offset, far: found) }
        }
        return nil
    }

    /// The stretch of text to search: from the bracket onwards, or up to and including it.
    private static func window(around offset: Int, forward: Bool, length: Int) -> NSRange {
        if forward { return NSRange(location: offset, length: min(scanLimit + 1, length - offset)) }
        let start = max(offset - scanLimit, 0)
        return NSRange(location: start, length: offset - start + 1)
    }
}
