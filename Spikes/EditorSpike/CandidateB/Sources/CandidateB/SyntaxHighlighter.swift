import AppKit
import CodeEditTextView
import SwiftTreeSitter

/// Minimal tree-sitter highlighter for the spike: whole-document parse, incremental re-parse on edit, and queries
/// limited to the ranges that are visible and not yet highlighted. Everything runs synchronously on the main thread
/// so that each step can be timed; a production version would move the initial parse of big files off the main thread.
@MainActor
final class SyntaxHighlighter {
    struct Timings {
        var initialParse: Double = 0
        var firstVisibleQueryAndApply: Double = 0
        var incrementalParse: [Double] = []
        var incrementalQueryAndApply: [Double] = []
    }

    private(set) var timings = Timings()
    private let parser = Parser()
    private let query: Query
    private var tree: MutableTree?
    private unowned let textView: TextView
    private let theme: SpikeTheme
    /// Character ranges whose attributes are up to date with the current tree.
    private var valid = IndexSet()
    private var pendingOldEnd: (offset: Int, point: Point)?
    private var isApplying = false
    private var hasPendingEdits = false

    init(textView: TextView, language: SpikeLanguage.Loaded, theme: SpikeTheme) throws {
        self.textView = textView
        self.query = language.highlights
        self.theme = theme
        try parser.setLanguage(language.language)
    }

    // MARK: Parsing

    private func readBlock() -> Parser.ReadBlock {
        let string = textView.textStorage.string as NSString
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

    /// Full parse of the document. Returns milliseconds.
    @discardableResult
    func parseDocument() -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        tree = parser.parse(tree: nil as Tree?, readBlock: readBlock())
        valid = IndexSet()
        timings.initialParse = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        return timings.initialParse
    }

    // MARK: Edits (driven by TextViewDelegate)

    func willReplace(range: NSRange) {
        pendingOldEnd = (range.max, point(at: range.max))
    }

    /// Called inside the text storage's editing transaction, once per replaced range (several with multi-cursor).
    /// Only records the edit in the tree; parsing waits for `editingFinished()`.
    func didReplace(range: NSRange, with string: String) {
        guard let tree else { return }
        let newLength = (string as NSString).length
        let delta = newLength - range.length
        let oldEnd = pendingOldEnd ?? (range.max, point(at: range.location))
        pendingOldEnd = nil
        tree.edit(InputEdit(
            startByte: range.location * 2,
            oldEndByte: oldEnd.offset * 2,
            newEndByte: (range.location + newLength) * 2,
            startPoint: point(at: range.location),
            oldEndPoint: oldEnd.point,
            newEndPoint: point(at: range.location + newLength)
        ))

        // Keep `valid` aligned with the new text and invalidate the edited lines.
        if delta > 0 {
            valid.shift(startingAt: range.location, by: delta)
        } else if delta < 0 {
            valid.remove(integersIn: range.location..<(range.location - delta))
            valid.shift(startingAt: range.location - delta, by: delta)
        }
        let storage = textView.textStorage.string as NSString
        let editedLines = storage.lineRange(for: NSRange(location: range.location, length: newLength))
        valid.remove(integersIn: editedLines.location..<editedLines.max)
        hasPendingEdits = true
    }

    /// Called after the editing transaction ended (TextView.textDidChangeNotification): one incremental re-parse,
    /// then re-highlight of the visible part of what changed.
    func editingFinished() {
        guard hasPendingEdits, let tree else { return }
        hasPendingEdits = false
        let start = DispatchTime.now().uptimeNanoseconds
        guard let newTree = parser.parse(tree: tree, readBlock: readBlock()) else { return }
        let changed = newTree.changedRanges(from: tree)
        self.tree = newTree
        timings.incrementalParse.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)

        let length = textView.textStorage.length
        for tsRange in changed {
            let lower = Int(tsRange.bytes.lowerBound) / 2
            let upper = min(Int(tsRange.bytes.upperBound) / 2, length)
            if lower < upper { valid.remove(integersIn: lower..<upper) }
        }

        let queryStart = DispatchTime.now().uptimeNanoseconds
        highlightVisible()
        timings.incrementalQueryAndApply.append(Double(DispatchTime.now().uptimeNanoseconds - queryStart) / 1_000_000)
    }

    // MARK: Highlighting

    /// Highlights whatever part of the visible range is not valid yet. Call after load, on scroll and after edits.
    func highlightVisible() {
        guard tree != nil, !isApplying, let visible = textView.visibleTextRange else { return }
        let wanted = IndexSet(integersIn: visible.location..<visible.max).subtracting(valid)
        for range in wanted.rangeView {
            highlight(NSRange(location: range.lowerBound, length: range.count))
        }
    }

    /// Queries and applies one range. Returns the number of captures applied.
    @discardableResult
    func highlight(_ requested: NSRange) -> Int {
        guard let tree, let root = tree.rootNode, let storage = textView.textStorage else { return 0 }
        let string = storage.string as NSString
        let range = NSIntersectionRange(string.lineRange(for: requested), NSRange(location: 0, length: string.length))
        guard range.length > 0 else { return 0 }

        let cursor = query.execute(node: root, in: tree)
        cursor.setRange(range)
        cursor.matchLimit = 256
        let context = Predicate.Context(textProvider: { nsRange, _ in
            NSMaxRange(nsRange) <= string.length ? string.substring(with: nsRange) : nil
        })
        let highlights = cursor.resolve(with: context).highlights()

        isApplying = true
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: theme.text, range: range)
        var applied = 0
        for named in highlights {
            guard let color = theme.color(forCapture: named.name),
                  let clipped = named.range.intersection(range), clipped.length > 0
            else { continue }
            storage.addAttribute(.foregroundColor, value: color, range: clipped)
            applied += 1
        }
        storage.endEditing()
        isApplying = false
        valid.insert(integersIn: range.location..<range.max)
        return applied
    }

    // MARK: Helpers

    private func point(at offset: Int) -> Point {
        guard let line = textView.layoutManager.textLineForOffset(offset) else { return .zero }
        return Point(row: line.index, column: (offset - line.range.location) * 2)
    }
}
