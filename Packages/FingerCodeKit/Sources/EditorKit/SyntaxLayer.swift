import Foundation
import SwiftTreeSitter

/// One tree of embedded code: the CSS of a `<style>` block, or all the HTML between a PHP file's tags.
/// The tree is parsed from its ranges of the document only (tree-sitter's included ranges).
@MainActor
final class SyntaxLayer {
    let languageID: String
    let grammar: Grammar
    let tree: MutableTree
    /// Code embedded in this layer's code, such as the CSS in the HTML of a PHP file.
    var children: [SyntaxLayer] = []

    init(languageID: String, grammar: Grammar, tree: MutableTree) {
        self.languageID = languageID
        self.grammar = grammar
        self.tree = tree
    }

    /// The document ranges the tree covers. Tree-sitter moves them along when an edit is applied to the tree.
    var ranges: [TSRange] { tree.includedRanges }

    /// UTF-16 offsets from the start of the first range to the end of the last.
    var span: Range<Int> {
        guard let first = ranges.first, let last = ranges.last else { return 0..<0 }
        return Int(first.bytes.lowerBound) / 2..<Int(last.bytes.upperBound) / 2
    }
}

extension TSRange {
    var utf16Range: Range<Int> { Int(bytes.lowerBound) / 2..<Int(bytes.upperBound) / 2 }

    func contains(utf16 offset: Int) -> Bool { utf16Range.contains(offset) }
}

extension Range<Int> {
    /// Overlapping or adjacent: an insertion right at the end of a region may have extended it.
    func touches(_ other: Range<Int>) -> Bool { lowerBound <= other.upperBound && other.lowerBound <= upperBound }
}

extension IndexSet {
    /// Whether any offset lies in `range` or right beside it. Applying an edit to a tree moves the edges of its
    /// ranges to the edit's edges, so a range that ends or starts at an edit may really have changed with it.
    func touches(_ range: Range<Int>) -> Bool {
        intersects(integersIn: Swift.max(range.lowerBound - 1, 0)..<(range.upperBound + 1))
    }

    /// Moves the offsets after a replacement at `location` that changed the length by `delta`.
    mutating func follow(replacementAt location: Int, delta: Int) {
        if delta > 0 {
            shift(startingAt: location, by: delta)
        } else if delta < 0 {
            remove(integersIn: location..<(location - delta))
            shift(startingAt: location - delta, by: delta)
        }
    }
}

extension Parser {
    /// Feeds the parser UTF-16 from `string`, 4 KB at a time. Pass an immutable snapshot: the parser must
    /// never read text that changes under it.
    static func readBlock(of string: NSString) -> ReadBlock {
        let length = string.length
        return { byteOffset, _ in
            let location = byteOffset / 2
            guard location < length else { return nil }
            let count = min(4096, length - location)
            var data = Data(count: count * 2)
            data.withUnsafeMutableBytes { buffer in
                guard let base = buffer.bindMemory(to: unichar.self).baseAddress else { return }
                string.getCharacters(base, range: NSRange(location: location, length: count))
            }
            return data
        }
    }
}
