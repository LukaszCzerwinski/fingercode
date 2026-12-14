import ClaudeBridge
import Foundation
import GitKit

extension ChangesModel.Review {
    /// What one step of a session edited, as its tool calls recorded it. The same file edited several times
    /// is listed once, with its edits in order.
    init(step number: Int, of turn: Turn, projectRoot: String) {
        var order: [String] = []
        var files: [String: GitDiff.FileDiff] = [:]
        for item in turn.items {
            guard case .tool(let call) = item, let edit = call.fileEdit else { continue }
            let file = Self.file(edit, projectRoot: projectRoot)
            if files[file.path] == nil {
                order.append(file.path)
                files[file.path] = file
            } else {
                files[file.path]?.hunks += file.hunks
            }
        }
        self.init(
            title: "Step \(number)", detail: "what this step edited, from the session's record",
            files: order.compactMap { files[$0] }, root: projectRoot)
    }

    /// What one tool call changed in its file, as the session's record has it.
    init(call: ToolCall, projectRoot: String) {
        let files = call.fileEdit.map { [Self.file($0, projectRoot: projectRoot)] } ?? []
        let name = files.first.map { ($0.path as NSString).lastPathComponent } ?? call.name
        self.init(
            title: "\(call.name) \(name)", detail: "this change alone, from the session's record", files: files,
            root: projectRoot, callID: call.id)
    }

    /// An edit as a file's diff. Paths inside the project are written from its root.
    private static func file(_ edit: FileEdit, projectRoot: String) -> GitDiff.FileDiff {
        let prefix = projectRoot.hasSuffix("/") ? projectRoot : projectRoot + "/"
        let path = edit.path.hasPrefix(prefix) ? String(edit.path.dropFirst(prefix.count)) : edit.path
        var file = GitDiff.FileDiff(
            oldPath: edit.isNewFile ? nil : path, newPath: path, status: edit.isNewFile ? .added : .modified)
        file.hunks = edit.hunks.map(Self.hunk)
        return file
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
