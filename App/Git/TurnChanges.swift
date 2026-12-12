import ClaudeBridge
import GitKit

extension ChangesModel.Review {
    /// What one step of a session edited, as its tool calls recorded it. The same file edited several times
    /// is listed once, with its edits in order.
    init(step number: Int, of turn: Turn, projectRoot: String) {
        var order: [String] = []
        var files: [String: GitDiff.FileDiff] = [:]
        let prefix = projectRoot.hasSuffix("/") ? projectRoot : projectRoot + "/"
        for item in turn.items {
            guard case .tool(let call) = item, let edit = call.fileEdit else { continue }
            let path = edit.path.hasPrefix(prefix) ? String(edit.path.dropFirst(prefix.count)) : edit.path
            if files[path] == nil {
                order.append(path)
                files[path] = GitDiff.FileDiff(
                    oldPath: edit.isNewFile ? nil : path, newPath: path, status: edit.isNewFile ? .added : .modified)
            }
            files[path]?.hunks += edit.hunks.map(Self.hunk)
        }
        self.init(
            title: "Step \(number)", detail: "what this step edited, from the session's record",
            files: order.compactMap { files[$0] })
    }

    private static func hunk(_ hunk: FileEdit.Hunk) -> GitDiff.Hunk {
        let lines = hunk.lines.map { line -> GitDiff.Line in
            let text = String(line.dropFirst())
            switch line.first {
            case "+": return GitDiff.Line(kind: .added, text: text)
            case "-": return GitDiff.Line(kind: .removed, text: text)
            default: return GitDiff.Line(kind: .context, text: text)
            }
        }
        let oldCount = lines.filter { $0.kind != .added }.count
        let newCount = lines.filter { $0.kind != .removed }.count
        return GitDiff.Hunk(
            oldStart: hunk.oldStart, oldCount: oldCount, newStart: hunk.newStart, newCount: newCount,
            header: "@@ -\(hunk.oldStart),\(oldCount) +\(hunk.newStart),\(newCount) @@", lines: lines)
    }
}
