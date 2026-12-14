import Foundation
import Observation

/// What the composer of one session holds: the draft and the prompts sent from it.
@MainActor
@Observable
public final class ComposerState {
    public init() {}

    public var draft = "" {
        didSet { if draft != oldValue { endsWithReference = false } }
    }
    public private(set) var sent: [String] = []
    /// Whether the draft ends in a file the field shows as a marker: nothing is being typed there.
    public private(set) var endsWithReference = false
    /// The files FingerCode put into this session's prompts, as they are written. A path with spaces
    /// cannot be told from prose by reading the prompt, so the field asks here what to show as a marker.
    @ObservationIgnored public private(set) var knownReferences: Set<String> = []
    /// Where the caret is in the draft (UTF-16), as the field last said: where dropped things go.
    @ObservationIgnored public var caret: Range<Int>?
    /// Whether something is being dragged over the field itself.
    public var isFieldDropTarget = false
    /// Position in `sent` while stepping through it with the arrow keys.
    private var recallIndex: Int?
    /// Bumped to move keyboard focus into the composer.
    public private(set) var focusRequests = 0

    public var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public func requestFocus() { focusRequests += 1 }

    /// The field's text changed by typing: the prompt it now holds, markers written out as paths.
    public func fieldChanged(to text: String, endsWithReference: Bool) {
        if draft != text { draft = text }
        if self.endsWithReference != endsWithReference { self.endsWithReference = endsWithReference }
    }

    /// Takes the draft for sending and remembers it.
    public func takeDraft() -> String? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if sent.last != text { sent.append(text) }
        if sent.count > 100 { sent.removeFirst(sent.count - 100) }
        draft = ""
        recallIndex = nil
        return text
    }

    /// Steps through earlier prompts: older with -1, newer with +1. Only when the field is empty or
    /// still shows a recalled prompt, so the arrows keep moving the cursor in a draft being written.
    /// Returns whether the key was used.
    public func recall(_ offset: Int) -> Bool {
        let showsRecalled = recallIndex.map { sent.indices.contains($0) && sent[$0] == draft } ?? false
        guard !sent.isEmpty, draft.isEmpty || showsRecalled else { return false }
        if !showsRecalled { recallIndex = nil }
        let next = (recallIndex ?? sent.count) + offset
        guard next >= 0 else { return true }
        if next >= sent.count {
            guard showsRecalled else { return false }
            recallIndex = nil
            draft = ""
        } else {
            recallIndex = next
            draft = sent[next]
        }
        return true
    }

    // MARK: Files

    /// What is being typed after an `@` at the end of the draft, when the draft ends in a file mention
    /// in progress. Empty right after the `@`.
    public var mentionQuery: String? {
        guard !endsWithReference,
            let token = draft.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace).last,
            token.hasPrefix("@")
        else { return nil }
        return String(token.dropFirst())
    }

    /// What is being typed after a `/` when the draft is one word starting with it: a command of the
    /// session. Empty right after the slash; nil once anything follows the command's name.
    public var commandQuery: String? {
        guard draft.hasPrefix("/"), !draft.contains(where: \.isWhitespace) else { return nil }
        return String(draft.dropFirst())
    }

    /// Replaces the command being typed with the chosen one, ready for its arguments.
    public func completeCommand(with name: String) {
        guard commandQuery != nil else { return }
        draft = "/" + name + " "
        recallIndex = nil
    }

    /// What is being typed after a `#` at the end of the draft: a search for a turn of another
    /// conversation to refer to. Empty right after the `#`. A `#` inside a word (an issue number in a
    /// sentence is still a token of its own, so it lists matches too; Esc dismisses them).
    public var referenceQuery: String? {
        guard let token = draft.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace).last,
            token.hasPrefix("#"), !token.dropFirst().hasPrefix("#")
        else { return nil }
        return String(token.dropFirst())
    }

    /// Replaces the `#query` being typed with a reference block on lines of its own.
    public func completeReference(with block: String) {
        guard let query = referenceQuery else { return }
        draft.removeLast(query.count + 1)
        if !draft.isEmpty, !draft.hasSuffix("\n") { draft += "\n" }
        draft += block + "\n\n"
        recallIndex = nil
    }

    /// How a file is written into a prompt: `@path` from the project root, which Claude Code reads as a
    /// file mention. A path with spaces, or one outside the project, goes in as a plain path.
    public nonisolated static func reference(to path: String, projectRoot: String) -> String {
        let root = projectRoot.hasSuffix("/") ? projectRoot : projectRoot + "/"
        let relative = path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
        let isInside = !relative.hasPrefix("/")
        return isInside && !relative.contains(where: \.isWhitespace) ? "@" + relative : relative
    }

    /// How some lines of a file are written into a prompt: the file as `reference(to:projectRoot:)` writes
    /// it, then `#L24-26` (or `#L24` for one line), the way Claude Code writes what an editor mentions and
    /// reads it back as those lines. `lines` count from 1; nil names the whole file.
    public nonisolated static func reference(to path: String, projectRoot: String, lines: ClosedRange<Int>?) -> String {
        let file = reference(to: path, projectRoot: projectRoot)
        guard let lines, lines.lowerBound > 0 else { return file }
        return file + PromptReferences.lineSuffix(lines)
    }

    /// Puts a file, or some of its lines, where the caret is, as the field shows it: a marker. The caret
    /// ends up after it, ready for the rest of the prompt.
    public func mention(_ reference: String) {
        guard !reference.isEmpty else { return }
        let end = add([.reference(reference)])
        caret = end..<end
    }

    /// Replaces the mention being typed with the chosen file.
    public func completeMention(with reference: String) {
        guard let query = mentionQuery else { return }
        knownReferences.insert(reference)
        draft.removeLast(query.count + 1)
        draft += reference + " "
        recallIndex = nil
    }

    /// Puts text where the caret is (or over the selection), as when a file, an image or a link is pasted
    /// or dropped: spaced from its neighbours, never glued to a word. Offsets are UTF-16, as text views
    /// count; out-of-range ones mean the end. Returns the offset just after what was put in. Pasted
    /// text is not `spaced`: it goes in exactly as it is.
    @discardableResult
    public func insert(_ text: String, replacing range: Range<Int>? = nil, spaced: Bool = true) -> Int {
        guard !text.isEmpty else { return range?.upperBound ?? draft.utf16.count }
        let count = draft.utf16.count
        let lower = min(max(range?.lowerBound ?? count, 0), count)
        let upper = min(max(range?.upperBound ?? count, lower), count)
        let start = String.Index(utf16Offset: lower, in: draft)
        let end = String.Index(utf16Offset: upper, in: draft)
        // A range that cuts a character in two falls back to the end.
        guard start.samePosition(in: draft.unicodeScalars) != nil, end.samePosition(in: draft.unicodeScalars) != nil
        else { return insert(text, replacing: nil, spaced: spaced) }
        let before = draft[..<start]
        let after = draft[end...]
        var piece = text
        if spaced, let last = before.last, !last.isWhitespace { piece = " " + piece }
        if spaced, after.first.map({ !$0.isWhitespace }) ?? true { piece += " " }
        draft = before + piece + after
        recallIndex = nil
        return lower + piece.utf16.count
    }

    /// Puts pasted or dropped things over `range`, or where the caret was last. The files among them
    /// are remembered, so the field shows them as markers.
    @discardableResult
    public func add(_ pieces: [PromptPiece], replacing range: Range<Int>? = nil) -> Int {
        for case .reference(let reference) in pieces { knownReferences.insert(reference) }
        return insert(pieces.map(\.written).joined(separator: " "), replacing: range ?? caret)
    }

    /// Adds files to the end of the draft, as when they are dropped on the composer.
    public func append(references: [String]) {
        guard !references.isEmpty else { return }
        if let last = draft.last, !last.isWhitespace { draft += " " }
        draft += references.joined(separator: " ") + " "
        recallIndex = nil
    }

    /// Puts quoted text into the draft, ready for a question to be written under it.
    public func quote(_ markdownQuote: String) {
        guard !markdownQuote.isEmpty else { return }
        if !draft.isEmpty, !draft.hasSuffix("\n") { draft += "\n" }
        draft += markdownQuote + "\n\n"
        recallIndex = nil
    }
}
