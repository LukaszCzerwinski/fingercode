import Foundation

extension GitDiff.FileDiff {
    /// A patch that applies one hunk of this file, or only some of its changed lines.
    ///
    /// This is the edit `git add -p` makes when a hunk is trimmed by hand. A forward patch (staging) turns each
    /// removal that was not chosen into context and leaves out each addition that was not chosen. A reverse
    /// patch (unstaging, discarding) is applied to the hunk's *new* side, so there it is the other way round.
    ///
    /// - Parameters:
    ///   - hunk: One of `hunks`.
    ///   - selection: Indices into `hunk.lines` of the changes to apply; nil applies them all. Context lines in
    ///     the selection are ignored.
    ///   - reverse: Whether the patch will be applied with `git apply --reverse`.
    /// - Returns: The patch text, or nil when there is nothing to apply: the selection holds no changed line, or
    ///   the file is binary or not valid UTF-8.
    public func patch(for hunk: GitDiff.Hunk, selecting selection: IndexSet? = nil, reverse: Bool) -> String? {
        guard !isBinary, !hasUndecodableText else { return nil }
        let changes = hunk.lines.indices.filter { hunk.lines[$0].kind == .added || hunk.lines[$0].kind == .removed }
        let isComplete = selection.map { chosen in changes.allSatisfy(chosen.contains) } ?? true
        var lines = PatchLine.selecting(selection, from: hunk, reverse: reverse)
        guard lines.contains(where: { $0.kind != .context }) else { return nil }
        lines = PatchLine.repairingLineEndings(lines, reverse: reverse)
        guard let header = patchHeader(reverse: reverse, isComplete: isComplete) else { return nil }

        let oldCount = lines.count { $0.kind != .added }
        let newCount = lines.count { $0.kind != .removed }
        // The side the patch is applied to keeps its place. A range of zero lines names the line before it.
        let anchorStart = reverse ? hunk.newStart : hunk.oldStart
        let anchorCount = reverse ? hunk.newCount : hunk.oldCount
        let position = anchorCount == 0 ? anchorStart + 1 : anchorStart
        let oldStart = oldCount == 0 ? position - 1 : position
        let newStart = newCount == 0 ? position - 1 : position
        return header + "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@\n" + lines.map(\.patchText).joined()
    }

    /// The lines that introduce this file in a patch.
    ///
    /// A hunk patch normally modifies a file that exists on both sides. It creates or deletes the file only
    /// when what remains of the hunk really is the whole file.
    private func patchHeader(reverse: Bool, isComplete: Bool) -> String? {
        if status == .added, !reverse || isComplete, let newPath {
            let name = Self.patchPath(newPath)
            return "diff --git \(name.old) \(name.new)\nnew file mode \(newMode ?? "100644")\n"
                + "--- /dev/null\n+++ \(name.new)\(name.terminator)\n"
        }
        if status == .deleted, reverse || isComplete, let oldPath {
            let name = Self.patchPath(oldPath)
            return "diff --git \(name.old) \(name.new)\ndeleted file mode \(oldMode ?? "100644")\n"
                + "--- \(name.old)\(name.terminator)\n+++ /dev/null\n"
        }
        // A reverse patch is applied to the state after the change, where a renamed file has its new name.
        guard let path = reverse ? newPath ?? oldPath : oldPath ?? newPath else { return nil }
        let name = Self.patchPath(path)
        return "diff --git \(name.old) \(name.new)\n--- \(name.old)\(name.terminator)\n"
            + "+++ \(name.new)\(name.terminator)\n"
    }

    /// `a/path` and `b/path` as git writes them: quoted with C escapes when the path has control characters,
    /// quotes or backslashes, and followed by a tab on `---`/`+++` lines when it has spaces.
    private static func patchPath(_ path: String) -> (old: String, new: String, terminator: String) {
        let needsQuoting = path.utf8.contains { $0 < 0x20 || $0 == 0x7F || $0 == UInt8(ascii: "\"") || $0 == 0x5C }
        guard needsQuoting else { return ("a/\(path)", "b/\(path)", path.contains(" ") ? "\t" : "") }
        var escaped = ""
        for scalar in path.unicodeScalars {
            switch scalar {
            case "\"": escaped += "\\\""
            case "\\": escaped += "\\\\"
            case "\t": escaped += "\\t"
            case "\n": escaped += "\\n"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F:
                let octal = String(scalar.value, radix: 8)
                escaped += "\\" + String(repeating: "0", count: 3 - octal.count) + octal
            default: escaped.unicodeScalars.append(scalar)
            }
        }
        return ("\"a/\(escaped)\"", "\"b/\(escaped)\"", "")
    }
}

/// One line of a patch under construction, with the missing-newline note folded into the line it describes.
private struct PatchLine {
    var kind: GitDiff.Line.Kind
    var text: String
    var endsWithNewline = true

    var patchText: String {
        let marker = kind == .added ? "+" : kind == .removed ? "-" : " "
        return marker + text + "\n" + (endsWithNewline ? "" : "\\ No newline at end of file\n")
    }

    /// Keeps, drops or neutralises each line of `hunk` according to the selection.
    static func selecting(_ selection: IndexSet?, from hunk: GitDiff.Hunk, reverse: Bool) -> [PatchLine] {
        var lines: [PatchLine] = []
        var previousWasKept = false
        for (offset, line) in hunk.lines.enumerated() {
            let isSelected = selection?.contains(offset) ?? true
            let kind: GitDiff.Line.Kind?
            switch line.kind {
            case .noNewline:
                if previousWasKept, let last = lines.indices.last { lines[last].endsWithNewline = false }
                continue
            case .context: kind = .context
            // An unchosen addition is absent from the old side but present in the new one; a removal, the reverse.
            case .added: kind = isSelected ? .added : reverse ? .context : nil
            case .removed: kind = isSelected ? .removed : reverse ? nil : .context
            }
            previousWasKept = kind != nil
            if let kind { lines.append(PatchLine(kind: kind, text: line.text)) }
        }
        return lines
    }

    /// Makes sure only the last line of each side lacks a newline.
    ///
    /// The side the patch is applied to is untouched by the selection, but the side it produces can end up with
    /// an unterminated line in its middle: the file's old last line, once another line is kept after it.
    static func repairingLineEndings(_ lines: [PatchLine], reverse: Bool) -> [PatchLine] {
        let absentKind: GitDiff.Line.Kind = reverse ? .added : .removed
        guard let lastProduced = lines.lastIndex(where: { $0.kind != absentKind }) else { return lines }
        var repaired: [PatchLine] = []
        for (offset, line) in lines.enumerated() {
            guard !line.endsWithNewline, line.kind != absentKind, offset < lastProduced else {
                repaired.append(line)
                continue
            }
            if line.kind == .context {
                // Unterminated where the patch applies, terminated in its result: that is a change of its own.
                repaired.append(PatchLine(kind: absentKind, text: line.text, endsWithNewline: false))
                repaired.append(PatchLine(kind: reverse ? .removed : .added, text: line.text))
            } else {
                repaired.append(PatchLine(kind: line.kind, text: line.text))
            }
        }
        return repaired
    }
}

extension GitClient {
    /// Applies patch text to the index (`cached`) or to the work tree: `git apply [--cached] [--reverse] -`.
    public func applyPatch(_ patch: String, cached: Bool, reverse: Bool, at directory: URL) async throws {
        var arguments = ["apply", "--whitespace=nowarn"]
        if cached { arguments.append("--cached") }
        if reverse { arguments.append("--reverse") }
        arguments.append("-")
        // Patch paths are relative to the top level, and below it git ignores those outside the current directory.
        let root = try await repositoryRoot(at: directory)
        try await checked(arguments, in: root, stdin: Data(patch.utf8))
    }

    /// Stages a hunk of an unstaged diff (`GitDiffScope.workTree`), or only the chosen `lines` of it:
    /// `git apply --cached`.
    public func stageHunk(
        _ hunk: GitDiff.Hunk, of file: GitDiff.FileDiff, lines: IndexSet? = nil, at directory: URL
    ) async throws {
        try await applyHunk(hunk, of: file, lines: lines, cached: true, reverse: false, at: directory)
    }

    /// Unstages a hunk of a staged diff (`GitDiffScope.index`), or only the chosen `lines` of it:
    /// `git apply --cached --reverse`.
    public func unstageHunk(
        _ hunk: GitDiff.Hunk, of file: GitDiff.FileDiff, lines: IndexSet? = nil, at directory: URL
    ) async throws {
        try await applyHunk(hunk, of: file, lines: lines, cached: true, reverse: true, at: directory)
    }

    /// Throws away a hunk of an unstaged diff (`GitDiffScope.workTree`) in the work tree, or only the chosen
    /// `lines` of it: `git apply --reverse`. This cannot be undone.
    public func discardHunk(
        _ hunk: GitDiff.Hunk, of file: GitDiff.FileDiff, lines: IndexSet? = nil, at directory: URL
    ) async throws {
        try await applyHunk(hunk, of: file, lines: lines, cached: false, reverse: true, at: directory)
    }

    private func applyHunk(
        _ hunk: GitDiff.Hunk, of file: GitDiff.FileDiff, lines: IndexSet?, cached: Bool, reverse: Bool,
        at directory: URL
    ) async throws {
        guard let patch = file.patch(for: hunk, selecting: lines, reverse: reverse) else {
            throw GitError(message: "No changed lines of \(file.path) are selected, or the file is not text.")
        }
        try await applyPatch(patch, cached: cached, reverse: reverse, at: directory)
    }
}
