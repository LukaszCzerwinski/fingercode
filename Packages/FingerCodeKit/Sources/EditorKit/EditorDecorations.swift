import AppKit
import CodeEditTextView

/// Draws search matches and the matching bracket pair behind the text, as shape layers inside the text view.
/// Layers sit above the text view's own drawing (selection, current line) and below its line views.
@MainActor
final class EditorDecorations {
    struct Content: Equatable {
        var matches: [NSRange] = []
        var currentMatch: NSRange?
        var brackets: [NSRange] = []
        var errors: [NSRange] = []
        var warnings: [NSRange] = []
    }

    private weak var textView: TextView?
    private let matchLayer = CAShapeLayer()
    private let currentLayer = CAShapeLayer()
    private let bracketLayer = CAShapeLayer()
    private let errorLayer = CAShapeLayer()
    private let warningLayer = CAShapeLayer()
    /// What is drawn right now. Ranges outside the visible text are never included.
    private(set) var content = Content()
    var theme: EditorTheme { didSet { applyColors() } }

    init(textView: TextView, theme: EditorTheme) {
        self.textView = textView
        self.theme = theme
        for layer in [matchLayer, currentLayer, bracketLayer, errorLayer, warningLayer] {
            layer.zPosition = -1
            layer.lineWidth = 1
            // Highlights must follow the text at once, not animate towards it.
            layer.actions = ["path": NSNull(), "fillColor": NSNull(), "strokeColor": NSNull()]
        }
        applyColors()
    }

    private func applyColors() {
        matchLayer.fillColor = theme.findMatch.cgColor
        matchLayer.strokeColor = nil
        currentLayer.fillColor = theme.findCurrentMatch.cgColor
        currentLayer.strokeColor = theme.bracketMatch.cgColor
        bracketLayer.fillColor = theme.bracketMatchFill.cgColor
        bracketLayer.strokeColor = theme.bracketMatch.cgColor
        for (layer, color) in [(errorLayer, theme.changeRemoved), (warningLayer, theme.changeModified)] {
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = 1.5
        }
    }

    /// Replaces everything drawn. Ranges must lie inside the text; empty ones are ignored.
    func show(_ content: Content) {
        guard let textView, let host = textView.layer else { return }
        for layer in [matchLayer, currentLayer, bracketLayer, errorLayer, warningLayer]
        where layer.superlayer !== host {
            host.addSublayer(layer)
        }
        self.content = content
        matchLayer.path = path(for: content.matches, in: textView)
        currentLayer.path = path(for: content.currentMatch.map { [$0] } ?? [], in: textView)
        bracketLayer.path = path(for: content.brackets, in: textView)
        errorLayer.path = underline(for: content.errors, in: textView)
        warningLayer.path = underline(for: content.warnings, in: textView)
    }

    /// A line under each range, at the foot of its text.
    private func underline(for ranges: [NSRange], in textView: TextView) -> CGPath? {
        let length = textView.textStorage.length
        let path = CGMutablePath()
        for range in ranges where range.length > 0 && range.location >= 0 && range.upperBound <= length {
            for rect in textView.layoutManager.rectsFor(range: range) where rect.width > 0 {
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY - 1.5))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 1.5))
            }
        }
        return path.isEmpty ? nil : path
    }

    private func path(for ranges: [NSRange], in textView: TextView) -> CGPath? {
        let length = textView.textStorage.length
        let path = CGMutablePath()
        for range in ranges where range.length > 0 && range.location >= 0 && range.upperBound <= length {
            for rect in textView.layoutManager.rectsFor(range: range) {
                let box = rect.insetBy(dx: -0.5, dy: 1.5)
                guard box.width > 0, box.height > 0 else { continue }
                let radius = min(2.5, box.width / 2, box.height / 2)
                path.addRoundedRect(in: box, cornerWidth: radius, cornerHeight: radius)
            }
        }
        return path.isEmpty ? nil : path
    }
}

// MARK: Keeping the decorations current

extension CodeEditorController {
    /// The most search matches drawn at once; a single very long line can hold far more than are visible.
    private static let drawnMatchLimit = 1000

    /// Recomputes decorations once, after whatever is changing the text, selection or viewport has finished.
    ///
    /// `finishingLayout` is false when the cause is the text view's own frame changing: that happens
    /// during layout, and asking for layout again from there can go round for ever (the frame settles
    /// between two sizes while a scroller comes and goes).
    func scheduleDecorationUpdate(finishingLayout: Bool = true) {
        guard isViewLoaded else { return }
        if finishingLayout { decorationUpdateFinishesLayout = true }
        guard !isDecorationUpdatePending else { return }
        isDecorationUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self, isDecorationUpdatePending else { return }
            updateDecorations()
        }
    }

    /// Recomputes the bracket match and the visible search matches now.
    func updateDecorations() {
        isDecorationUpdatePending = false
        let finishesLayout = decorationUpdateFinishesLayout
        decorationUpdateFinishesLayout = false
        guard isViewLoaded, let decorations else { return }
        // Rects come from laid-out lines, so finish any layout an edit left pending.
        if finishesLayout { textView.layoutSubtreeIfNeeded() }
        var content = EditorDecorations.Content()
        if let visible = textView.visibleTextRange {
            if find.isVisible {
                find.refreshIfNeeded()
                content.currentMatch = find.currentMatch.flatMap { $0.intersection(visible) == nil ? nil : $0 }
                content.matches = find.matches(in: visible, limit: Self.drawnMatchLimit)
                    .filter { $0 != content.currentMatch }
            }
            if let pair = bracketPair() {
                content.brackets = [pair.near, pair.far].sorted().map { NSRange(location: $0, length: 1) }
                    .filter { $0.intersection(visible) != nil }
            }
            for problem in problems where problem.mark != .note {
                guard let range = range(of: problem), range.intersection(visible) != nil else { continue }
                if problem.mark == .error { content.errors.append(range) } else { content.warnings.append(range) }
            }
        }
        decorations.show(content)
    }

    /// The text a problem covers. A problem with no width is given the token (or character) it starts at.
    func range(of problem: EditorProblem) -> NSRange? {
        let layout = textView.layoutManager
        guard let first = layout?.textLineForIndex(problem.startLine),
            let last = layout?.textLineForIndex(problem.endLine)
        else { return nil }
        let length = textView.textStorage.length
        let start = min(first.range.location + problem.startCharacter, first.range.upperBound, length)
        var end = min(last.range.location + problem.endCharacter, last.range.upperBound, length)
        if end <= start {
            let text = textView.textStorage.mutableString
            end = start
            // Up to the end of the token: a name, a number or a quoted string.
            let stops = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;()[]{}"))
            while end < min(first.range.upperBound, length), let scalar = Unicode.Scalar(text.character(at: end)),
                !stops.contains(scalar)
            {
                end += 1
            }
            if end == start { end = min(start + 1, length) }
        }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    /// The bracket next to the cursor and its partner. Only with a single cursor and no selection.
    func bracketPair() -> BracketMatcher.Pair? {
        let selections = selectedRanges
        guard selections.count == 1, let cursor = selections.first, cursor.length == 0,
            cursor.location <= textView.textStorage.length
        else { return nil }
        var owner: BracketMatcher.TokenOwner?
        if let highlighter { owner = { highlighter.bracketOwner(at: $0, character: $1) } }
        // The live string, not a copy: this runs on every cursor movement and only reads.
        return BracketMatcher.match(in: textView.textStorage.mutableString, cursor: cursor.location, tokenOwner: owner)
    }
}
