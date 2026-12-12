import AppKit
import CodeEditTextView

/// The selections around one command, so undo and redo put the cursor back where the user had it.
struct UndoSelections {
    let before: [NSRange]
    let after: [NSRange]
}

// MARK: Editing commands

extension CodeEditorController {
    /// The current selections, lowest first.
    var selectedRanges: [NSRange] { textView.selectionManager.textSelections.map(\.range) }

    /// The first selection, or the start of the document in the rare case that there is none.
    var primarySelection: NSRange { selectedRanges.first ?? NSRange(location: 0, length: 0) }

    /// Runs a line command on a snapshot of the text and the current selections. Does nothing when the text
    /// cannot be edited or there is no selection to act on.
    private func run(_ command: (NSString, [NSRange]) -> TextEdit?) {
        let selections = selectedRanges
        guard textView.isEditable, !textView.hasMarkedText(), !selections.isEmpty else { return }
        apply(command(textView.textStorage.string as NSString, selections))
    }

    /// Comments or uncomments the selected lines with the language's line-comment token (⌘/).
    /// Does nothing in languages that only have block comments.
    @objc public func toggleLineComment(_ sender: Any? = nil) {
        guard let prefix = Language.lineComment(forID: languageID) else { return }
        run { EditCommands.toggleLineComment(in: $0, selections: $1, prefix: prefix) }
    }

    /// Moves the selected lines above the line before them (⌥↑).
    @objc public func moveLinesUp(_ sender: Any? = nil) {
        run { EditCommands.moveLines(in: $0, selections: $1, up: true) }
    }

    /// Moves the selected lines below the line after them (⌥↓).
    @objc public func moveLinesDown(_ sender: Any? = nil) {
        run { EditCommands.moveLines(in: $0, selections: $1, up: false) }
    }

    /// Copies the selected lines below themselves and moves the selection onto the copy (⇧⌘D).
    @objc public func duplicateLines(_ sender: Any? = nil) {
        run { EditCommands.duplicateLines(in: $0, selections: $1) }
    }

    /// Return: a line break that keeps the current indentation and deepens it after an opening bracket.
    public func insertIndentedNewline() {
        let style = indentStyle
        let languageID = languageID
        run { EditCommands.insertNewline(in: $0, selections: $1, style: style, languageID: languageID) }
    }

    /// Tab: indents the lines of a multi-line selection, otherwise inserts a tab or spaces per `indentStyle`.
    public func insertTabOrIndent() {
        let style = indentStyle
        run { EditCommands.insertTab(in: $0, selections: $1, style: style) }
    }

    /// Adds one indent level to the selected lines.
    @objc public func indentLines(_ sender: Any? = nil) {
        let style = indentStyle
        run { EditCommands.indentLines(in: $0, selections: $1, style: style) }
    }

    /// Shift-Tab: removes one indent level from the selected lines.
    @objc public func outdentLines(_ sender: Any? = nil) {
        let style = indentStyle
        run { EditCommands.outdentLines(in: $0, selections: $1, style: style) }
    }

    // MARK: Applying an edit

    /// Applies a command's edit as one undo step and sets the selections it asks for.
    /// Returns false, changing nothing, when there is no edit or the text cannot be edited right now.
    @discardableResult
    func apply(_ edit: TextEdit?) -> Bool {
        guard let edit, textView.isEditable, !textView.hasMarkedText() else { return false }
        guard edit.range.location >= 0, edit.range.upperBound <= textView.textStorage.length,
            edit.range.length > 0 || !edit.replacement.isEmpty
        else { return false }

        let before = selectedRanges
        let origin = scrollView.contentView.bounds.origin
        let undoManager = textView.undoManager
        // The old selections mean nothing in the new text; drop them so the text view does not scroll to one.
        textView.selectionManager.setSelectedRanges([])
        undoManager?.beginUndoGrouping()
        textView.replaceCharacters(in: edit.range, with: edit.replacement, skipUpdateSelection: true)
        undoManager?.endUndoGrouping()
        setSelections(edit.selections)
        if let undoManager {
            undoSelections[undoManager.undoCount] = UndoSelections(before: before, after: selectedRanges)
        }

        // The text view may have scrolled to where the old selection was; go back, then follow the new one.
        if scrollView.contentView.bounds.origin != origin { scrollView.contentView.scroll(to: origin) }
        revealSelection()
        return true
    }

    /// Sets selections, clamped to the document. Never leaves the editor without a selection.
    func setSelections(_ ranges: [NSRange]) {
        let length = textView.textStorage.length
        let clamped = ranges.map { range -> NSRange in
            let location = min(max(range.location, 0), length)
            return NSRange(location: location, length: min(max(range.length, 0), length - location))
        }
        textView.selectionManager.setSelectedRanges(clamped.isEmpty ? [NSRange(location: 0, length: 0)] : clamped)
    }

    /// Scrolls the least amount that brings the first selection's start into view, clear of the gutter.
    func revealSelection() {
        defer { scrollView.reflectScrolledClipView(scrollView.contentView) }
        guard let range = selectedRanges.first, var rect = textView.layoutManager.rectForOffset(range.location)
        else { return }
        rect.origin.x -= gutter.frame.width
        rect.size.width += gutter.frame.width + 2
        textView.scrollToVisible(rect)
    }

    // MARK: Undo

    func observeUndo() {
        // The undo manager replays its edits inside one text-storage transaction, during which the text view's
        // line table is behind the text. If a selection is off screen then, the text view lays out lines to
        // scroll to it and reads past the end of the shortened text. Without a selection it does not scroll;
        // the undo manager sets its own selection when it is done.
        observe(.NSUndoManagerWillUndoChange, textView.undoManager) {
            $0.textView.selectionManager.setSelectedRanges([])
        }
        observe(.NSUndoManagerWillRedoChange, textView.undoManager) {
            $0.textView.selectionManager.setSelectedRanges([])
        }
        observe(.NSUndoManagerDidUndoChange, textView.undoManager) { $0.restoreSelections(afterUndo: true) }
        observe(.NSUndoManagerDidRedoChange, textView.undoManager) { $0.restoreSelections(afterUndo: false) }
    }

    /// The undo manager selects the text it restored. For our commands, put back the selections recorded
    /// around the command instead. Both notifications arrive while the step is off the undo stack.
    private func restoreSelections(afterUndo: Bool) {
        // Undo and redo report each change while the text view's line table is still behind the text, so the
        // highlighter could not colour everything then. Now it can.
        highlighter?.highlightVisible()
        lineHighlighter?.highlightVisible()
        guard let undoManager = textView.undoManager, let entry = undoSelections[undoManager.undoCount + 1] else {
            return
        }
        setSelections(afterUndo ? entry.before : entry.after)
        revealSelection()
    }

    /// Called after every change to the text, whoever made it.
    func documentDidChange() {
        if let undoManager = textView.undoManager, !undoManager.isUndoing, !undoManager.isRedoing {
            // A new edit replaced whatever undo step used to sit at this depth and above.
            let depth = undoManager.undoCount
            undoSelections = undoSelections.filter { $0.key < depth }
        }
        // Whatever happened, a selection must never point outside the text: the next edit would act on it.
        let length = textView.textStorage.length
        if selectedRanges.contains(where: { $0.location > length || $0.upperBound > length }) {
            setSelections(selectedRanges)
        }
        find.textDidChange()
        scheduleDecorationUpdate()
    }
}
