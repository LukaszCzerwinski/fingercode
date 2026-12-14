import AppKit
import FingerCodeCore

/// A key pressed in the prompt field that the composer may want for itself.
enum PromptKey {
    case send, newline, up, down, tab, escape
    /// ⌃S or ⌃Return: send now, past the queue, as the same keys do in Claude Code.
    case sendNow
}

/// The text view of the prompt field. It shows the prompt with each file it names as a marker, while
/// the prompt itself (`ComposerState.draft`) stays plain text with the paths written out: that is what
/// is sent, and what Copy puts on the clipboard.
final class PromptTextView: NSTextView {
    weak var composer: ComposerState?
    var projectRoot = ""
    /// The folders that are projects of the workspace, with each one's colour: named in a prompt, such
    /// a folder is shown as the project, not as any folder.
    var projects: [String: NSColor] = [:]
    /// Returns whether the key was used.
    var onKey: (PromptKey) -> Bool = { _ in false }
    var onFocus: (Bool) -> Void = { _ in }
    /// A marker was double-clicked: the path of its file, and the first line it names (from 1).
    var onOpen: (String, Int?) -> Void = { _, _ in }
    /// Set while the text is being changed to match the draft, not by the user.
    private(set) var isShowingDraft = false

    // MARK: The prompt and the field's text

    /// A marker: where it is in the field's text, and where and how long it is in the prompt.
    private struct Placed {
        var location: Int
        var promptLocation: Int
        var promptLength: Int
        var reference: String
    }

    private var placedMarkers: [Placed] {
        guard let storage = textStorage else { return [] }
        var found: [Placed] = []
        var shift = 0
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, run, _ in
            guard let marker = value as? ReferenceAttachment else { return }
            let length = marker.reference.utf16.count
            for index in run.location..<NSMaxRange(run) {
                found.append(
                    Placed(
                        location: index, promptLocation: index + shift, promptLength: length,
                        reference: marker.reference))
                shift += length - 1
            }
        }
        return found
    }

    var endsWithMarker: Bool {
        guard let storage = textStorage, storage.length > 0 else { return false }
        return storage.attribute(.attachment, at: storage.length - 1, effectiveRange: nil) is ReferenceAttachment
    }

    /// A range of the field's text as a range of the prompt (UTF-16).
    func promptRange(of range: NSRange) -> Range<Int> {
        let markers = placedMarkers
        func offset(_ location: Int) -> Int {
            location + markers.filter { $0.location < location }.reduce(0) { $0 + $1.promptLength - 1 }
        }
        return offset(range.location)..<offset(NSMaxRange(range))
    }

    /// A place in the prompt as a place in the field's text. One inside a marker's path goes to the
    /// marker's start, or with `roundingUp` to its end; the place in the prompt that is, comes back too.
    private func fieldOffset(_ promptOffset: Int, roundingUp: Bool) -> (field: Int, prompt: Int) {
        var shift = 0
        for marker in placedMarkers {
            if promptOffset <= marker.promptLocation { break }
            let end = marker.promptLocation + marker.promptLength
            if promptOffset < end {
                return roundingUp ? (marker.location + 1, end) : (marker.location, marker.promptLocation)
            }
            shift += marker.promptLength - 1
        }
        return (promptOffset - shift, promptOffset)
    }

    /// Makes the field show `draft`, changing only what differs: markers elsewhere stay as they are,
    /// the caret lands after what was put in, and the change can be undone like typing.
    func show(_ draft: String) {
        guard let storage = textStorage, !hasMarkedText() else { return }
        let old = storage.promptText
        guard let change = PromptReferences.change(from: old, to: draft) else { return }
        let start = fieldOffset(change.range.lowerBound, roundingUp: false)
        let end = fieldOffset(change.range.upperBound, roundingUp: true)
        let range = NSRange(location: start.field, length: max(0, end.field - start.field))
        // Markers the range takes in are written out again with the rest, and found again.
        var replaced: Set<String> = []
        storage.enumerateAttribute(.attachment, in: range) { value, _, _ in
            if let marker = value as? ReferenceAttachment { replaced.insert(marker.reference) }
        }
        let widened = PromptReferences.Change(range: start.prompt..<max(start.prompt, end.prompt), caret: change.caret)
        let text = widened.replacement(in: draft, oldLength: old.utf16.count)
        let replacement = attributed(text, alsoKnown: replaced)
        guard shouldChangeText(in: range, replacementString: replacement.string) else { return }
        isShowingDraft = true
        storage.replaceCharacters(in: range, with: replacement)
        didChangeText()
        isShowingDraft = false
        var caret = min(fieldOffset(change.caret, roundingUp: true).field, storage.length)
        if caret < storage.length {
            let whole = (storage.string as NSString).rangeOfComposedCharacterSequence(at: caret)
            if whole.location != caret { caret = NSMaxRange(whole) }
        }
        setSelectedRange(NSRange(location: caret, length: 0))
        typingAttributes = PromptStyle.attributes
        scrollRangeToVisible(selectedRange())
    }

    /// Text for the field: the files it names as markers.
    private func attributed(_ text: String, alsoKnown: Set<String>) -> NSAttributedString {
        let files = FileManager.default
        let known = (composer?.knownReferences ?? []).union(alsoKnown)
        let segments = PromptReferences.segments(in: text, projectRoot: projectRoot, known: known) { path in
            var isDirectory: ObjCBool = false
            guard files.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
            return isDirectory.boolValue ? .folder : .file
        }
        let result = NSMutableAttributedString()
        for segment in segments {
            switch segment {
            case .text(let text):
                result.append(NSAttributedString(string: text, attributes: PromptStyle.attributes))
            case .reference(let reference, let path):
                let folder = URL(fileURLWithPath: path).standardizedFileURL.path
                result.append(PromptStyle.marker(reference: reference, path: path, projectTint: projects[folder]))
            }
        }
        return result
    }

    /// The height the whole text needs.
    var contentHeight: CGFloat {
        guard let layoutManager, let textContainer else { return 0 }
        layoutManager.ensureLayout(for: textContainer)
        return ceil(layoutManager.usedRect(for: textContainer).height) + textContainerInset.height * 2
    }

    // MARK: Keys and focus

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.type == .keyDown, window?.firstResponder === self, event.keyCode == 36 || event.keyCode == 76,
            held == .command, onKey(.send)
        {
            return true
        }
        // ⌃Return and ⌃S (key 1).
        if event.type == .keyDown, window?.firstResponder === self, held == .control,
            [36, 76, 1].contains(event.keyCode), onKey(.sendNow)
        {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func doCommand(by selector: Selector) {
        let key: PromptKey? =
            switch selector {
            case #selector(insertNewline(_:)): .newline
            case #selector(moveUp(_:)): .up
            case #selector(moveDown(_:)): .down
            case #selector(insertTab(_:)): .tab
            case #selector(cancelOperation(_:)): .escape
            default: nil
            }
        if let key, onKey(key) { return }
        // Esc would otherwise open the system's word completions.
        if key == .escape { return }
        super.doCommand(by: selector)
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus(true) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onFocus(false) }
        return resigned
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let marker = marker(at: convert(event.locationInWindow, from: nil)) {
            onOpen(marker.path, marker.lines?.lowerBound)
            return
        }
        super.mouseDown(with: event)
    }

    private func marker(at point: NSPoint) -> ReferenceAttachment? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let place = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: place, in: textContainer)
        let box = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard box.contains(place) else { return nil }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        return storage.attribute(.attachment, at: index, effectiveRange: nil) as? ReferenceAttachment
    }

    // MARK: Copy, paste and drop

    /// Only plain text leaves the field: a copied prompt has paths where the markers are.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        selectedRange().length > 0 ? [.string] : []
    }

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let storage = textStorage else { return false }
        let text = selectedRanges.map { storage.promptText(in: $0.rangeValue) }.joined(separator: "\n")
        guard !text.isEmpty else { return false }
        pboard.declareTypes([.string], owner: nil)
        return pboard.setString(text, forType: .string)
    }

    override func paste(_ sender: Any?) {
        insert(from: .general, at: selectedRange())
    }

    override func pasteAsPlainText(_ sender: Any?) { paste(sender) }
    override func pasteAsRichText(_ sender: Any?) { paste(sender) }

    /// Puts what a pasteboard holds into the prompt: files and pictures as markers, text as it is.
    @discardableResult
    private func insert(from pasteboard: NSPasteboard, at range: NSRange) -> Bool {
        guard let composer, isEditable else { return false }
        let place = promptRange(of: range)
        let end: Int
        if let pieces = ComposerAttachments.pieces(from: pasteboard, projectRoot: projectRoot) {
            end = composer.add(pieces, replacing: place)
        } else if let text = pasteboard.string(forType: .string), !text.isEmpty {
            end = composer.insert(text, replacing: place, spaced: false)
        } else {
            return false
        }
        show(composer.draft)
        // Also when the same text went over itself and nothing had to change: the caret ends up after it.
        let caret = NSRange(location: fieldOffset(end, roundingUp: true).field, length: 0)
        if selectedRange() != caret { setSelectedRange(caret) }
        scrollRangeToVisible(caret)
        return true
    }

    /// What the field takes from a pasteboard, pasted or dropped. Without the files and pictures here,
    /// Paste stays switched off while one of them is what was copied.
    private static let takenTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .png, .tiff, .string]

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { Self.takenTypes }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        let pastes = [#selector(paste(_:)), #selector(pasteAsPlainText(_:)), #selector(pasteAsRichText(_:))]
        if let action = item.action, pastes.contains(action) {
            return isEditable && NSPasteboard.general.availableType(from: Self.takenTypes) != nil
        }
        return super.validateUserInterfaceItem(item)
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { Self.takenTypes }

    override func dragOperation(for dragInfo: NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        .copy
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        composer?.isFieldDropTarget = true
        return super.draggingEntered(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        composer?.isFieldDropTarget = false
        super.draggingExited(sender)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        composer?.isFieldDropTarget = false
        super.draggingEnded(sender)
    }

    /// Dropped things go where they are dropped, not where the caret was.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        composer?.isFieldDropTarget = false
        let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        guard insert(from: sender.draggingPasteboard, at: NSRange(location: index, length: 0)) else { return false }
        window?.makeFirstResponder(self)
        return true
    }

    /// Text is not dragged about inside the field: a marker dragged as text would land as its path.
    override func dragSelection(with event: NSEvent, offset mouseOffset: NSSize, slideBack: Bool) -> Bool { false }
}
