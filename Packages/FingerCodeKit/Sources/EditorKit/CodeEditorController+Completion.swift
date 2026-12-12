import AppKit

/// Something a language server offers to write at the cursor.
public struct EditorCompletion: Sendable, Equatable {
    public var label: String
    public var detail: String?
    public var insertText: String

    public init(label: String, detail: String?, insertText: String) {
        self.label = label
        self.detail = detail
        self.insertText = insertText
    }
}

extension CodeEditorController {
    /// The identifier being typed, ending at the cursor. Empty when the cursor follows something else.
    func completionPrefixRange() -> NSRange? {
        guard selectedRanges.count == 1, let cursor = selectedRanges.first, cursor.length == 0 else { return nil }
        let text = textView.textStorage.mutableString
        guard cursor.location <= text.length else { return nil }
        var start = cursor.location
        while start > 0, let scalar = Unicode.Scalar(text.character(at: start - 1)),
            CharacterSet.alphanumerics.contains(scalar) || scalar == "_"
        {
            start -= 1
        }
        return NSRange(location: start, length: cursor.location - start)
    }

    static func matching(_ completions: [EditorCompletion], prefix: String) -> [EditorCompletion] {
        CompletionOffer.matching(completions, prefix: prefix)
    }

    /// Whether the list of completions is open.
    public var isOfferingCompletions: Bool { completionOffer != nil }

    private func typed(in range: NSRange) -> (prefix: String, before: Character?) {
        let text = textView.textStorage.mutableString
        let before = range.location > 0 ? text.substring(with: NSRange(location: range.location - 1, length: 1)) : ""
        return (text.substring(with: range), before.first)
    }

    /// Lists completions under the cursor, narrowed as typing goes on. Arrows move the pick, Return or
    /// Tab writes it over what was typed so far, Esc closes the list. `automatic` is for an offer nobody
    /// asked for: it stays silent when there is nothing to offer or typing has moved on.
    public func showCompletions(_ completions: [EditorCompletion], automatic: Bool = false) {
        guard let range = completionPrefixRange(), textView.isEditable else { return }
        let (prefix, before) = typed(in: range)
        // The list is driven by keys typed into the editor, so the editor must have the keyboard: an offer
        // nobody asked for waits for that, one that was asked for takes it.
        if automatic {
            guard isFocused, CompletionOffer.isWorthAsking(prefix: prefix, characterBefore: before) else { return }
        } else if !isFocused {
            focus()
        }
        guard let offer = CompletionOffer(all: completions, start: range.location, prefix: prefix) else {
            dismissCompletions()
            if !automatic { NSSound.beep() }
            return
        }
        // Offering only the very word that is already typed would be noise.
        if automatic, offer.shown.count == 1, offer.chosen.insertText == prefix {
            dismissCompletions()
            return
        }
        completionOffer = offer
        presentCompletions()
    }

    private func presentCompletions() {
        guard let offer = completionOffer, let window = view.window,
            let rect = textView.layoutManager.rectForOffset(offer.start)
        else { return }
        let panel = completionPanel ?? CompletionPanel()
        completionPanel = panel
        panel.onChoose = { [weak self] row in
            self?.completionOffer?.select(row)
            self?.acceptCompletion()
        }
        let line = window.convertToScreen(textView.convert(rect, to: nil))
        panel.show(offer.shown, selected: offer.selected, font: theme.font, under: line, in: window)
    }

    public func dismissCompletions() {
        completionRequest?.cancel()
        completionOffer = nil
        completionPanel?.hide()
    }

    /// Writes the picked completion over what was typed so far.
    func acceptCompletion() {
        guard let offer = completionOffer, let range = completionPrefixRange(), range.location == offer.start else {
            dismissCompletions()
            return
        }
        let text = offer.chosen.insertText
        dismissCompletions()
        let end = range.location + (text as NSString).length
        _ = apply(TextEdit(range: range, replacement: text, selections: [NSRange(location: end, length: 0)]))
    }

    /// Keys that belong to the open list. Returns whether the key was used.
    func handleCompletionKey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard completionOffer != nil, !textView.hasMarkedText(),
            modifiers.isDisjoint(with: [.command, .option, .control, .shift])
        else { return false }
        switch keyCode {
        case 125, 126:
            completionOffer?.move(by: keyCode == 125 ? 1 : -1)
            if let selected = completionOffer?.selected { completionPanel?.select(selected) }
        case 36, 76, 48: acceptCompletion()
        case 53: dismissCompletions()
        default: return false
        }
        return true
    }

    /// After the owner changed the text: narrows an open list, or asks for one when typing has reached
    /// a place worth completing.
    func completionTextChanged() {
        let length = textView.textStorage.length
        let grewByOne = length == completionTextLength + 1
        completionTextLength = length
        guard let range = completionPrefixRange() else { return dismissCompletions() }
        let (prefix, before) = typed(in: range)
        if let offer = completionOffer {
            guard range.location == offer.start, completionOffer?.retype(prefix) == true else {
                return dismissCompletions()
            }
            presentCompletions()
            return
        }
        completionRequest?.cancel()
        guard grewByOne, onCompletionWanted != nil,
            CompletionOffer.isWorthAsking(prefix: prefix, characterBefore: before)
        else { return }
        let request = DispatchWorkItem { [weak self] in
            guard let self, self.completionOffer == nil else { return }
            self.onCompletionWanted?()
        }
        completionRequest = request
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: request)
    }

    /// After the cursor moved: the list goes when the cursor leaves the word it was opened for.
    func completionSelectionChanged() {
        guard let offer = completionOffer else { return }
        if completionPrefixRange()?.location != offer.start { dismissCompletions() }
    }

    /// After scrolling: the list follows its line.
    func completionViewportChanged() {
        if completionOffer != nil { presentCompletions() }
    }
}
