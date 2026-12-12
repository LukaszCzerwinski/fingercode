import AppKit
import CodeEditTextView

/// Colours a text view with a `LineSyntax`: lines in view that are not coloured yet, and after an edit only the
/// lines it touched. Nothing spans lines, so there is no state to keep but which lines are up to date.
@MainActor
final class LineHighlighter {
    private let syntax: LineSyntax
    private weak var textView: TextView?
    private let baseColor: NSColor
    private let baseFont: NSFont
    private let commentFont: NSFont
    private let colors: EditorTheme.CaptureColors
    /// Character ranges whose colours are up to date.
    private var valid = IndexSet()
    private var isApplying = false

    init(textView: TextView, syntax: LineSyntax, theme: EditorTheme) {
        self.textView = textView
        self.syntax = syntax
        baseColor = theme.text
        baseFont = theme.font
        commentFont = theme.commentFont
        colors = theme.captureColors()
    }

    /// Called once per replaced range, inside the text storage's editing transaction.
    func didReplace(range: NSRange, with string: String) {
        guard let textView else { return }
        let newLength = (string as NSString).length
        valid.follow(replacementAt: range.location, delta: newLength - range.length)
        let storage = textView.textStorage.string as NSString
        let location = min(range.location, storage.length)
        let lines = storage.lineRange(
            for: NSRange(location: location, length: min(newLength, storage.length - location)))
        valid.remove(integersIn: lines.location..<lines.max)
    }

    /// Colours whatever part of the visible range is not up to date. Call after load, on scroll and after edits.
    func highlightVisible() {
        guard !isApplying, let textView, let stale = textView.visibleTextRange else { return }
        let length = textView.textStorage.length
        guard let visible = stale.intersection(NSRange(location: 0, length: length)) else { return }
        let wanted = IndexSet(integersIn: visible.location..<visible.max).subtracting(valid)
        for range in wanted.rangeView { highlight(NSRange(location: range.lowerBound, length: range.count)) }
    }

    private func highlight(_ requested: NSRange) {
        guard let storage = textView?.textStorage else { return }
        let string = storage.string as NSString
        guard requested.location >= 0, requested.max <= string.length else { return }
        let range = string.lineRange(for: requested)
        guard range.length > 0 else { return }
        isApplying = true
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: baseColor, range: range)
        storage.addAttribute(.font, value: baseFont, range: range)
        var lineStart = range.location
        while lineStart < range.max {
            var contentsEnd = 0
            var lineEnd = 0
            string.getLineStart(
                nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: lineStart, length: 0))
            let line = string.substring(with: NSRange(location: lineStart, length: contentsEnd - lineStart)) as NSString
            for token in syntax.tokens(in: line) {
                guard let color = colors.color(for: token.name) else { continue }
                let piece = NSRange(location: lineStart + token.range.location, length: token.range.length)
                storage.addAttribute(.foregroundColor, value: color, range: piece)
                if token.name == "comment" { storage.addAttribute(.font, value: commentFont, range: piece) }
            }
            guard lineEnd > lineStart else { break }
            lineStart = lineEnd
        }
        storage.endEditing()
        isApplying = false
        valid.insert(integersIn: range.location..<range.max)
    }
}
