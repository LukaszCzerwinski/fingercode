import AppKit
import EditorKit
import Foundation
import GitKit
import Observation

/// One open file. Shared by every tab that shows it, in any editor group.
@MainActor
@Observable
final class EditorDocument: Identifiable {
    enum Content: Equatable {
        case loading
        case text
        case image
        /// Played in the editor: a film or a sound.
        case media(MediaKind)
        case binary(size: Int)
        case unreadable(String)
    }

    enum MediaKind: Equatable {
        case video, audio
    }

    struct Jump: Equatable {
        let line: Int
        let column: Int
        let token: Int
    }

    let id = UUID()
    private(set) var url: URL
    /// `url` in its standard form, which is what language servers and their reports are matched by.
    /// Kept here because working it out costs enough to show when it is asked for every open file.
    @ObservationIgnored private(set) var standardizedURL: URL
    private(set) var language: EditorKit.Language
    private(set) var content: Content = .loading

    /// Buffer text, always with `\n` line endings.
    private(set) var text = ""
    /// Bumped whenever `text` changes; views compare it to know when to re-read.
    private(set) var contentVersion = 0
    /// The editor view that produced the latest change, so it does not re-apply its own edit.
    private(set) var lastEditor: UUID?

    private(set) var file: TextFile?
    private(set) var isDirty = false
    /// Disk content that differs from unsaved edits; set until the user resolves it.
    private(set) var conflict: TextFile?
    private(set) var isDeletedOnDisk = false
    private(set) var saveError: String?

    var cursorLine = 1
    var cursorColumn = 1
    var selection = NSRange(location: 0, length: 0)
    var scrollOffset: CGFloat = 0
    private(set) var pendingJump: Jump?
    /// Completions to list at the cursor; the token tells one request from the next.
    struct Completions: Equatable {
        let items: [EditorCompletion]
        /// Offered while typing, not asked for: shown only if it still fits what is typed.
        let automatic: Bool
        let token: Int
    }
    private(set) var pendingCompletions: Completions?

    func offer(_ items: [EditorCompletion], automatic: Bool = false) {
        pendingCompletions = Completions(
            items: items, automatic: automatic, token: (pendingCompletions?.token ?? 0) + 1)
    }

    /// What the language server says about the symbol last asked about; shown under the editor.
    var symbolInfo: String?
    /// Set when the document was opened deliberately; the editor view takes keyboard focus and clears it.
    var wantsFocus = false
    /// Markdown opens as a page to read and SVG as a picture; the source is one switch away.
    var showsPreview = true
    var hasPreview: Bool { Self.previewedLanguages.contains(language.id) && content == .text }
    private static let previewedLanguages: Set<String> = ["markdown", "svg"]

    var name: String { url.lastPathComponent }
    var lineCount: Int { text.utf8.reduce(1) { $1 == 0x0A ? $0 + 1 : $0 } }
    private(set) var isLimited = false

    /// The file as committed, to mark changed lines against. Nil when there is nothing to compare with.
    var committedText: String? {
        didSet { if committedText != oldValue { scheduleLineChanges(after: .zero) } }
    }
    /// Who last changed each line of the file on disk; empty outside a repository.
    var blame: [GitBlameRange] = []
    /// Lines that differ from the committed file, by 0-based index.
    private(set) var lineChanges: [Int: LineChange] = [:]
    @ObservationIgnored private var lineChangesTask: Task<Void, Never>?

    init(url: URL) {
        self.url = url
        standardizedURL = url.standardizedFileURL
        language = EditorKit.Language.detect(for: url)
    }

    /// Files up to this size are read on the spot: that takes well under a millisecond, and the editor
    /// shows the file in the frame it was asked for instead of an empty pane first.
    private static let immediateLoadLimit = 512 * 1024

    /// Reads a small file at once. False when the file is large or its size is unknown: `load()` then
    /// reads it off the main thread.
    func loadIfSmall() -> Bool {
        if let shown = Self.shownContent(for: url) {
            content = shown
            return true
        }
        guard let size = DiskFingerprint.of(url)?.size, size <= Self.immediateLoadLimit else { return false }
        take(Result { try TextFileIO.read(url) })
        return true
    }

    func load() async {
        let url = url
        if let shown = Self.shownContent(for: url) {
            content = shown
            return
        }
        take(await Task.detached { Result { try TextFileIO.read(url) } }.value)
    }

    /// Pictures, films and sounds, which are shown as such and never read as text.
    private static func shownContent(for url: URL) -> Content? {
        let pathExtension = url.pathExtension.lowercased()
        if Language.imageExtensions.contains(pathExtension) { return .image }
        if Language.videoExtensions.contains(pathExtension) { return .media(.video) }
        if Language.audioExtensions.contains(pathExtension) { return .media(.audio) }
        return nil
    }

    private func take(_ result: Result<LoadedFile, any Error>) {
        switch result {
        case .success(.text(let loaded)):
            adopt(loaded)
            content = .text
        case .success(.binary(let size)):
            content = .binary(size: size)
        case .failure(let error):
            content = .unreadable(error.localizedDescription)
        }
    }

    private func adopt(_ loaded: TextFile) {
        file = loaded
        text = loaded.text
        isLimited = lineCount > TextFileIO.fullFeatureLineLimit
        isDirty = false
        conflict = nil
        isDeletedOnDisk = false
        lastEditor = nil
        contentVersion += 1
        scheduleLineChanges(after: .zero)
    }

    /// Recomputes the change marks off the main thread; while typing, once the keys rest.
    private func scheduleLineChanges(after delay: Duration) {
        lineChangesTask?.cancel()
        guard let committedText, !isLimited else {
            if !lineChanges.isEmpty { lineChanges = [:] }
            return
        }
        let text = text
        lineChangesTask = Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let marks = await Task.detached(priority: .utility) {
                LineChanges.marks(old: committedText, new: text)
            }.value
            guard !Task.isCancelled, marks != lineChanges else { return }
            lineChanges = marks
        }
    }

    /// Called by an editor view on every user edit.
    func userEdited(_ newText: String, from editor: UUID) {
        text = newText
        lastEditor = editor
        contentVersion += 1
        scheduleLineChanges(after: .milliseconds(200))
        if let file {
            isDirty = newText.utf8.count != file.text.utf8.count || newText != file.text
        }
    }

    func jump(toLine line: Int, column: Int = 1) {
        pendingJump = Jump(line: line, column: column, token: (pendingJump?.token ?? 0) + 1)
        wantsFocus = true
    }

    func retarget(to newURL: URL) {
        url = newURL
        standardizedURL = newURL.standardizedFileURL
        language = EditorKit.Language.detect(for: newURL)
    }

    // MARK: Saving

    /// Saves the buffer. If the file changed on disk since we read it, raises a conflict instead of overwriting.
    func save() async {
        guard content == .text, var file else { return }
        saveError = nil
        let url = url
        let buffer = text
        let known = file.fingerprint
        if !isDeletedOnDisk {
            let change = await Task.detached {
                ExternalChange.detect(at: url, known: known, bufferText: buffer, isDirty: true)
            }.value
            if case .conflict(let disk) = change {
                conflict = disk
                return
            }
        }
        file.text = buffer
        let toWrite = file
        let result = await Task.detached { Result { try TextFileIO.write(toWrite, to: url) } }.value
        switch result {
        case .success(let fingerprint):
            file.fingerprint = fingerprint
            self.file = file
            isDirty = text != buffer
            isDeletedOnDisk = false
            conflict = nil
        case .failure(let error):
            saveError = error.localizedDescription
        }
    }

    // MARK: Changes from outside

    /// Re-checks the file on disk. Clean buffers reload; dirty ones raise a conflict. Never overwrites silently.
    func checkDisk() async {
        guard content == .text, let file else { return }
        let url = url
        let buffer = text
        let dirty = isDirty
        let change = await Task.detached {
            ExternalChange.detect(at: url, known: file.fingerprint, bufferText: buffer, isDirty: dirty)
        }.value
        // The buffer moved on while we were reading; the next event will re-check.
        guard buffer == text else { return }
        switch change {
        case .none(let fingerprint):
            self.file?.fingerprint = fingerprint
            if isDeletedOnDisk { isDeletedOnDisk = false }
        case .reload(let disk):
            adopt(disk)
        case .conflict(let disk):
            conflict = disk
        case .deleted:
            isDeletedOnDisk = true
        case .becameBinary:
            content = .binary(size: DiskFingerprint.of(url)?.size ?? 0)
        }
    }

    /// Conflict resolution: discard my edits and take what is on disk.
    func loadFromDisk() {
        if let conflict { adopt(conflict) }
    }

    /// Conflict resolution: keep my edits; the next save overwrites the disk version knowingly.
    func keepMine() {
        guard let conflict else { return }
        file?.fingerprint = conflict.fingerprint
        self.conflict = nil
    }

    func dismissSaveError() { saveError = nil }
}
