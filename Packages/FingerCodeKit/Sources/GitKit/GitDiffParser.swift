import Foundation

/// Reads git's patch format one line at a time.
///
/// It works on bytes rather than on a `String`: Swift treats `\r\n` as one character, so splitting text on
/// newlines would silently merge the lines of files with Windows line endings.
struct GitDiffParser {
    private typealias Bytes = ArraySlice<UInt8>

    private let lines: [Bytes]
    private var index = 0
    private var files: [GitDiff.FileDiff] = []

    init(_ data: Data) {
        var lines = [UInt8](data).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        self.lines = lines
    }

    mutating func parse() -> GitDiff {
        while index < lines.count {
            let line = lines[index]
            if let rest = Self.remainder(of: line, after: "diff --git ") {
                let paths = Self.pathsOfGitHeader(rest)
                files.append(GitDiff.FileDiff(oldPath: paths?.old, newPath: paths?.new))
                index += 1
            } else if let rest = Self.remainder(of: line, after: "diff --cc ")
                ?? Self.remainder(of: line, after: "diff --combined ")
            {
                let path = Self.decodePath(rest)
                files.append(GitDiff.FileDiff(oldPath: path, newPath: path, status: .unmerged))
                index += 1
            } else if files.last.map({ $0.status == .unmerged }) ?? true {
                // Before the first file there is nothing to read, and a combined diff's body is not parsed.
                index += 1
            } else if line.starts(with: Array("@@ ".utf8)) {
                parseHunk()
            } else {
                readFileHeader(line, into: &files[files.count - 1])
                index += 1
            }
        }
        return GitDiff(files: files.map(Self.finished))
    }

    // MARK: File headers

    private func readFileHeader(_ line: Bytes, into file: inout GitDiff.FileDiff) {
        if let mode = Self.remainder(of: line, after: "old mode ") {
            file.oldMode = Self.string(mode)
        } else if let mode = Self.remainder(of: line, after: "new mode ") {
            file.newMode = Self.string(mode)
        } else if let mode = Self.remainder(of: line, after: "new file mode ") {
            file.status = .added
            file.newMode = Self.string(mode)
        } else if let mode = Self.remainder(of: line, after: "deleted file mode ") {
            file.status = .deleted
            file.oldMode = Self.string(mode)
        } else if let path = Self.remainder(of: line, after: "rename from ") {
            file.status = .renamed
            file.oldPath = Self.decodePath(path)
        } else if let path = Self.remainder(of: line, after: "rename to ") {
            file.newPath = Self.decodePath(path)
        } else if let path = Self.remainder(of: line, after: "copy from ") {
            file.status = .copied
            file.oldPath = Self.decodePath(path)
        } else if let path = Self.remainder(of: line, after: "copy to ") {
            file.newPath = Self.decodePath(path)
        } else if let index = Self.remainder(of: line, after: "index ") {
            // `index <old>..<new> <mode>` states the mode only when the change left it alone.
            let fields = Self.string(index).split(separator: " ")
            if fields.count == 2 {
                file.oldMode = file.oldMode ?? String(fields[1])
                file.newMode = file.newMode ?? String(fields[1])
            }
        } else if let path = Self.remainder(of: line, after: "--- ") {
            if let path = Self.pathOfFileLine(path) { file.oldPath = path }
        } else if let path = Self.remainder(of: line, after: "+++ ") {
            if let path = Self.pathOfFileLine(path) { file.newPath = path }
        } else if line.starts(with: Array("Binary files ".utf8)) || line.elementsEqual(Array("GIT binary patch".utf8)) {
            file.isBinary = true
        }
    }

    /// Settles what only the whole header can tell: an added file has no old path, a deleted one no new path.
    private static func finished(_ file: GitDiff.FileDiff) -> GitDiff.FileDiff {
        var file = file
        if file.status == .added { file.oldPath = nil }
        if file.status == .deleted { file.newPath = nil }
        return file
    }

    // MARK: Hunks

    private mutating func parseHunk() {
        let header = Self.string(lines[index])
        index += 1
        guard let range = Self.rangesOfHunkHeader(header) else { return }
        var hunk = GitDiff.Hunk(
            oldStart: range.oldStart, oldCount: range.oldCount, newStart: range.newStart, newCount: range.newCount,
            header: header)
        // The header's counts, not the look of a line, decide where the hunk ends: a removed line reading
        // `-- x` is printed as `--- x` and must not be taken for the next file's header.
        var oldRemaining = range.oldCount
        var newRemaining = range.newCount
        while index < lines.count, oldRemaining > 0 || newRemaining > 0 {
            let line = lines[index]
            let kind: GitDiff.Line.Kind
            switch line.first {
            case UInt8(ascii: "+"): kind = .added
            case UInt8(ascii: "-"): kind = .removed
            case UInt8(ascii: "\\"): kind = .noNewline
            case UInt8(ascii: " "), nil: kind = .context  // Some tools strip the lone space of an empty line.
            default:
                files[files.count - 1].hunks.append(hunk)
                return
            }
            if kind != .added, kind != .noNewline { oldRemaining -= 1 }
            if kind != .removed, kind != .noNewline { newRemaining -= 1 }
            hunk.lines.append(decodedLine(kind, from: line))
            index += 1
        }
        if index < lines.count, lines[index].first == UInt8(ascii: "\\") {
            hunk.lines.append(decodedLine(.noNewline, from: lines[index]))
            index += 1
        }
        files[files.count - 1].hunks.append(hunk)
    }

    private mutating func decodedLine(_ kind: GitDiff.Line.Kind, from bytes: Bytes) -> GitDiff.Line {
        // The marker is one byte, or two (`\ `) for the missing-newline note.
        let content = bytes.dropFirst(kind == .noNewline ? 2 : 1)
        if let text = String(validating: content, as: UTF8.self) {
            return GitDiff.Line(kind: kind, text: text)
        }
        files[files.count - 1].hasUndecodableText = true
        return GitDiff.Line(kind: kind, text: String(decoding: content, as: UTF8.self))
    }

    private struct HunkRanges {
        var oldStart: Int
        var oldCount: Int
        var newStart: Int
        var newCount: Int
    }

    /// Reads `@@ -12,7 +12,9 @@`; a count left out means one line.
    private static func rangesOfHunkHeader(_ header: String) -> HunkRanges? {
        let fields = header.split(separator: " ", maxSplits: 4)
        guard fields.count >= 4, fields[1].hasPrefix("-"), fields[2].hasPrefix("+"), fields[3] == "@@" else {
            return nil
        }
        func range(_ field: Substring) -> (start: Int, count: Int)? {
            let numbers = field.dropFirst().split(separator: ",")
            guard let first = numbers.first, let start = Int(first) else { return nil }
            guard numbers.count > 1 else { return (start, 1) }
            guard let count = Int(numbers[1]) else { return nil }
            return (start, count)
        }
        guard let old = range(fields[1]), let new = range(fields[2]) else { return nil }
        return HunkRanges(oldStart: old.start, oldCount: old.count, newStart: new.start, newCount: new.count)
    }

    // MARK: Paths

    private static func string(_ bytes: Bytes) -> String { String(decoding: bytes, as: UTF8.self) }

    private static func remainder(of line: Bytes, after prefix: String) -> Bytes? {
        let prefix = Array(prefix.utf8)
        return line.starts(with: prefix) ? line.dropFirst(prefix.count) : nil
    }

    /// A path as git prints it: verbatim, or in double quotes with C escapes when it has unusual characters.
    private static func decodePath(_ bytes: Bytes) -> String {
        guard bytes.first == UInt8(ascii: "\"") else { return string(bytes) }
        return string(ArraySlice(unquote(bytes).path))
    }

    /// The path on a `---` or `+++` line, without its `a/` or `b/` prefix; nil for `/dev/null`.
    private static func pathOfFileLine(_ bytes: Bytes) -> String? {
        var bytes = bytes
        // Git puts a tab after a name containing spaces, so tools can tell where it ends.
        if bytes.last == UInt8(ascii: "\t") { bytes = bytes.dropLast() }
        let path = decodePath(bytes)
        return path == "/dev/null" ? nil : String(path.dropFirst(2))
    }

    /// The two paths of `diff --git a/<old> b/<new>`.
    ///
    /// Unquoted names may contain spaces, which makes the line ambiguous. Like git, this relies on the two
    /// names being identical whenever nothing later in the header (`rename from`, `---`) spells them out.
    private static func pathsOfGitHeader(_ rest: Bytes) -> (old: String, new: String)? {
        if rest.first == UInt8(ascii: "\"") {
            let (old, remainder) = unquote(rest)
            let new = decodePath(remainder.drop { $0 == UInt8(ascii: " ") })
            return (String(string(ArraySlice(old)).dropFirst(2)), String(new.dropFirst(2)))
        }
        let half = (rest.count - 1) / 2
        let old = rest.prefix(half)
        let new = rest.dropFirst(half + 1)
        if rest.count % 2 == 1, old.dropFirst(2).elementsEqual(new.dropFirst(2)) {
            return (string(old.dropFirst(2)), string(new.dropFirst(2)))
        }
        // Different names: a rename or copy, whose header lines will state both paths exactly.
        let text = string(rest)
        guard let separator = text.range(of: " b/") else { return nil }
        return (String(text[..<separator.lowerBound].dropFirst(2)), String(text[separator.upperBound...]))
    }

    /// Decodes a double-quoted, C-escaped name starting at the opening quote; also returns what follows it.
    private static func unquote(_ bytes: Bytes) -> (path: [UInt8], remainder: Bytes) {
        let escapes: [UInt8: UInt8] = [
            UInt8(ascii: "a"): 7, UInt8(ascii: "b"): 8, UInt8(ascii: "t"): 9, UInt8(ascii: "n"): 10,
            UInt8(ascii: "v"): 11, UInt8(ascii: "f"): 12, UInt8(ascii: "r"): 13,
        ]
        var result: [UInt8] = []
        var position = bytes.startIndex + 1
        while position < bytes.endIndex, bytes[position] != UInt8(ascii: "\"") {
            guard bytes[position] == UInt8(ascii: "\\"), position + 1 < bytes.endIndex else {
                result.append(bytes[position])
                position += 1
                continue
            }
            let escaped = bytes[position + 1]
            let octal = bytes[(position + 1)...].prefix(3)
            if octal.count == 3, octal.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "7")).contains($0) }) {
                result.append(octal.reduce(0) { ($0 << 3) | ($1 - UInt8(ascii: "0")) })
                position += 4
            } else {
                result.append(escapes[escaped] ?? escaped)
                position += 2
            }
        }
        return (result, bytes[min(position + 1, bytes.endIndex)...])
    }
}
