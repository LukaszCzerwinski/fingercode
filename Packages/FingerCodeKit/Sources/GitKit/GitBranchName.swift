import Foundation

extension GitClient {
    /// Whether git would accept `name` for a branch, by the rules of `git check-ref-format --branch`.
    ///
    /// Checked locally so a text field can validate on every keystroke without starting a process.
    public static func isValidBranchName(_ name: String) -> Bool {
        guard !name.isEmpty, name != "HEAD", name != "@", !name.hasPrefix("-") else { return false }
        guard !name.hasPrefix("/"), !name.hasSuffix("/"), !name.hasSuffix(".") else { return false }
        for sequence in ["..", "@{", "//"] where name.contains(sequence) { return false }
        let forbidden = Set(" ~^:?*[\\".unicodeScalars)
        for scalar in name.unicodeScalars
        where scalar.value < 0x20 || scalar.value == 0x7F || forbidden.contains(scalar) {
            return false
        }
        return name.split(separator: "/").allSatisfy { !$0.hasPrefix(".") && !$0.hasSuffix(".lock") }
    }

    /// Turns a task title into a branch name: ASCII, lowercase, words joined by dashes.
    ///
    /// Accents are folded and other scripts transliterated (`Zażółć gęślą jaźń` gives `zazolc-gesla-jazn`). The
    /// result is cut at a word boundary where possible to stay within `maxLength`. Nil when the title contains
    /// no letter or digit at all.
    public static func suggestedBranchName(fromTitle title: String, maxLength: Int = 50) -> String? {
        let transliteration = StringTransform("Any-Latin; Latin-ASCII")
        let latin = title.applyingTransform(transliteration, reverse: false) ?? title
        var slug = ""
        for character in latin.lowercased() {
            if character.isASCII, character.isLetter || character.isNumber {
                slug.append(character)
            } else if character == "'" || character == "\u{2019}" {
                continue  // "can't" reads better as "cant" than as "can-t".
            } else if !slug.isEmpty, !slug.hasSuffix("-") {
                slug.append("-")
            }
        }
        if slug.count > maxLength {
            let endsOnWord = slug.dropFirst(maxLength).first == "-"
            slug = String(slug.prefix(maxLength))
            // Dropping a half-cut last word is worth it unless that would throw away most of the name.
            if !endsOnWord, let dash = slug.lastIndex(of: "-"), slug.distance(from: dash, to: slug.endIndex) <= 20 {
                slug = String(slug[..<dash])
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        return slug.isEmpty ? nil : slug
    }
}
