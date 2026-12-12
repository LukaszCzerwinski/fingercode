import AppKit
import CodeEditTextView
import SwiftTreeSitter

/// Tree-sitter highlighting for one text view: a full parse on load, an incremental re-parse per edit,
/// and highlight queries limited to visible ranges that are not coloured yet. Code in another language inside
/// the file (CSS and JavaScript in HTML, HTML in PHP) is parsed and coloured with its own grammar on top.
@MainActor
final class SyntaxHighlighter {
    private let parser = Parser()
    private let grammar: Grammar
    private let query: Query
    private let embedded = EmbeddedSyntax()
    private var tree: MutableTree?
    private weak var textView: TextView?
    private let baseColor: NSColor
    private let baseFont: NSFont
    private let commentFont: NSFont
    private let colors: EditorTheme.CaptureColors
    /// Character ranges whose colours are up to date with the current tree.
    private var valid = IndexSet()
    /// Character offsets typed or deleted since the last parse, for deciding which embedded trees to re-parse.
    private var edited = IndexSet()
    private var pendingOldEnd: (offset: Int, point: Point)?
    private var isApplying = false
    private var hasPendingEdits = false
    private var needsFullParse = false

    init?(textView: TextView, grammar: Grammar, theme: EditorTheme) {
        self.textView = textView
        self.grammar = grammar
        query = grammar.highlights
        baseColor = theme.text
        baseFont = theme.font
        commentFont = theme.commentFont
        colors = theme.captureColors()
        do { try parser.setLanguage(grammar.language) } catch { return nil }
    }

    // MARK: Parsing

    var treeDescription: String? { tree?.rootNode?.sExpressionString }

    /// The embedded trees as language ids and character ranges, outer before inner, for tests.
    var embeddedLayers: [(id: String, ranges: [NSRange])] {
        var result: [(id: String, ranges: [NSRange])] = []
        func visit(_ layers: [SyntaxLayer]) {
            for layer in layers {
                result.append((layer.languageID, layer.ranges.map { NSRange($0.utf16Range) }))
                visit(layer.children)
            }
        }
        visit(embedded.layers)
        return result
    }

    /// A snapshot of the text: the parser must never read text that changes under it.
    private func snapshot() -> NSString { (textView?.textStorage.string ?? "") as NSString }

    func parseDocument() {
        let text = snapshot()
        tree = parser.parse(tree: nil as Tree?, readBlock: Parser.readBlock(of: text))
        if let tree { embedded.rebuild(host: tree, grammar: grammar, text: text) }
        valid = IndexSet()
        edited = IndexSet()
    }

    // MARK: Edits (driven by TextViewDelegate)

    func willReplace(range: NSRange) {
        pendingOldEnd = (range.max, point(at: range.max))
    }

    /// Called inside the text storage's editing transaction, once per replaced range (several with multiple
    /// cursors). Only records the edit; parsing waits for `editingFinished()`.
    func didReplace(range: NSRange, with string: String) {
        guard let tree, let textView else { return }
        guard let pending = pendingOldEnd, pending.offset == range.max else {
            // The edit was not announced, so the tree cannot be patched: start over from the text.
            pendingOldEnd = nil
            needsFullParse = true
            hasPendingEdits = true
            return
        }
        let newLength = (string as NSString).length
        let delta = newLength - range.length
        let oldEnd = pending
        pendingOldEnd = nil
        let edit = InputEdit(
            startByte: range.location * 2,
            oldEndByte: oldEnd.offset * 2,
            newEndByte: (range.location + newLength) * 2,
            startPoint: point(at: range.location),
            oldEndPoint: oldEnd.point,
            newEndPoint: point(at: range.location + newLength))
        tree.edit(edit)
        embedded.edit(edit)

        // Keep `valid` and `edited` aligned with the new text, then mark the edit.
        valid.follow(replacementAt: range.location, delta: delta)
        edited.follow(replacementAt: range.location, delta: delta)
        // A deletion leaves no characters behind; its position still counts as edited.
        edited.insert(integersIn: range.location..<(range.location + max(newLength, 1)))
        let storage = textView.textStorage.string as NSString
        let editedLines = storage.lineRange(for: NSRange(location: range.location, length: newLength))
        valid.remove(integersIn: editedLines.location..<editedLines.max)
        hasPendingEdits = true
    }

    /// Called after the editing transaction ended: one incremental re-parse, then re-colour what changed.
    func editingFinished() {
        guard hasPendingEdits, let tree, let textView else { return }
        hasPendingEdits = false
        if needsFullParse {
            needsFullParse = false
            parseDocument()
            highlightVisible()
            return
        }
        let text = snapshot()
        guard let newTree = parser.parse(tree: tree, readBlock: Parser.readBlock(of: text)) else {
            parseDocument()
            highlightVisible()
            return
        }
        var changed = IndexSet()
        for tsRange in newTree.changedRanges(from: tree) { changed.insert(integersIn: tsRange.utf16Range) }
        self.tree = newTree
        changed.formUnion(
            embedded.update(
                host: newTree, grammar: grammar, text: text, affected: changed.union(edited), edited: edited))
        edited = IndexSet()
        let length = textView.textStorage.length
        for range in changed.rangeView where range.lowerBound < length {
            valid.remove(integersIn: range.lowerBound..<min(range.upperBound, length))
        }
        highlightVisible()
    }

    // MARK: Highlighting

    /// Colours whatever part of the visible range is not valid yet. Call after load, on scroll and after edits.
    func highlightVisible() {
        guard tree != nil, !isApplying, let textView, let stale = textView.visibleTextRange else { return }
        // During undo and redo the line table is behind the text, so the visible range can reach past the end.
        let length = textView.textStorage.length
        guard let visible = stale.intersection(NSRange(location: 0, length: length)) else { return }
        let wanted = IndexSet(integersIn: visible.location..<visible.max).subtracting(valid)
        for range in wanted.rangeView {
            highlight(NSRange(location: range.lowerBound, length: range.count))
        }
    }

    private func highlight(_ requested: NSRange) {
        guard let tree, let root = tree.rootNode, let storage = textView?.textStorage else { return }
        let string = storage.string as NSString
        guard requested.location >= 0, requested.max <= string.length else { return }
        let range = NSIntersectionRange(string.lineRange(for: requested), NSRange(location: 0, length: string.length))
        guard range.length > 0 else { return }

        let cursor = query.execute(node: root, in: tree)
        cursor.setRange(range)
        cursor.matchLimit = 256
        let context = Predicate.Context(textProvider: { nsRange, _ in
            NSMaxRange(nsRange) <= string.length ? string.substring(with: nsRange) : nil
        })
        let highlights = cursor.resolve(with: context).highlights()

        isApplying = true
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: baseColor, range: range)
        storage.addAttribute(.font, value: baseFont, range: range)
        for named in highlights {
            guard let color = colors.color(for: named.name),
                let clipped = named.range.intersection(range), clipped.length > 0
            else { continue }
            storage.addAttribute(.foregroundColor, value: color, range: clipped)
            if named.name.hasPrefix("comment") { storage.addAttribute(.font, value: commentFont, range: clipped) }
        }
        for pass in embedded.passes(in: range, context: context) {
            for plain in pass.ranges {
                storage.addAttribute(.foregroundColor, value: baseColor, range: plain)
                storage.addAttribute(.font, value: baseFont, range: plain)
            }
            for (name, piece) in pass.highlights {
                guard let color = colors.color(for: name) else { continue }
                storage.addAttribute(.foregroundColor, value: color, range: piece)
                if name.hasPrefix("comment") { storage.addAttribute(.font, value: commentFont, range: piece) }
            }
        }
        storage.endEditing()
        isApplying = false
        valid.insert(integersIn: range.location..<range.max)
    }

    // MARK: Brackets

    /// The id of the syntax node that directly contains the bracket token at `offset`. Nil when the character
    /// there is not a token of its own (a bracket inside a string or comment), and while the tree is behind
    /// the text in the middle of an edit. Inside embedded code the embedded tree decides.
    func bracketOwner(at offset: Int, character: unichar) -> UInt? {
        guard !hasPendingEdits, offset >= 0, offset < Int(Int32.max) / 2,
            let root = (embedded.tree(containing: offset) ?? tree)?.rootNode
        else { return nil }
        let bytes = UInt32(offset * 2)..<UInt32(offset * 2 + 2)
        guard let node = root.descendant(in: bytes), node.byteRange == bytes,
            node.nodeType == String(utf16CodeUnits: [character], count: 1)
        else { return nil }
        return node.parent?.id
    }

    private func point(at offset: Int) -> Point {
        guard let line = textView?.layoutManager.textLineForOffset(offset) else { return .zero }
        return Point(row: line.index, column: (offset - line.range.location) * 2)
    }
}
