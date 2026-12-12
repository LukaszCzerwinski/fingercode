import Foundation

/// Where a session came from and where it works, when it is not simply "a session in the project folder":
/// a task handed over by another session, possibly in a git work tree of its own.
public struct SessionLineage: Codable, Equatable, Sendable {
    /// The tab of the session that delegated the task.
    public var parentTabID: UUID?
    /// The task as it was given.
    public var task: String?
    /// The work tree the session runs in, as an absolute path; nil for the project folder.
    public var worktreePath: String?
    public var branch: String?
    /// The branch the work tree was started from, which a result is compared with and merged into.
    public var baseBranch: String?
    /// A folder of the workspace the session runs in instead of the project folder, as an absolute path.
    public var folderPath: String?

    public init(
        parentTabID: UUID? = nil, task: String? = nil, worktreePath: String? = nil, branch: String? = nil,
        baseBranch: String? = nil, folderPath: String? = nil
    ) {
        self.folderPath = folderPath
        self.parentTabID = parentTabID
        self.task = task
        self.worktreePath = worktreePath
        self.branch = branch
        self.baseBranch = baseBranch
    }
}

/// The texts that pass between a session and the one it delegates to.
public enum Delegation {
    /// A tab title for a delegated task: its first line, shortened.
    public static func title(forTask task: String, limit: Int = 40) -> String {
        let line =
            task.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix(">") && !$0.hasPrefix("Reference:") } ?? "Delegated task"
        guard line.count > limit else { return line }
        return line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Where work trees for a project go: beside the project, in `<project>-worktrees/<branch>`, with the
    /// slashes of a branch name flattened. Outside the project folder, so the project's own tools (search,
    /// builds, file watchers) do not see a second copy of the code.
    public static func worktreeDirectory(forProject project: URL, branch: String) -> URL {
        let name = branch.map { $0 == "/" || $0 == ":" ? "-" : $0 }
        return project.deletingLastPathComponent()
            .appendingPathComponent(project.lastPathComponent + "-worktrees", isDirectory: true)
            .appendingPathComponent(String(name), isDirectory: true)
    }

    /// Sessions in the order a roster lists them: each one followed by the sessions it delegated to, with
    /// how deep it sits. A session whose parent is gone is listed at the top level.
    public static func tree<ID: Hashable>(_ nodes: [(id: ID, parent: ID?)]) -> [(id: ID, depth: Int)] {
        let known = Set(nodes.map(\.id))
        var children: [ID: [ID]] = [:]
        var roots: [ID] = []
        for node in nodes {
            if let parent = node.parent, known.contains(parent), parent != node.id {
                children[parent, default: []].append(node.id)
            } else {
                roots.append(node.id)
            }
        }
        var ordered: [(id: ID, depth: Int)] = []
        var visited = Set<ID>()
        func visit(_ id: ID, _ depth: Int) {
            guard visited.insert(id).inserted else { return }
            ordered.append((id, depth))
            for child in children[id] ?? [] { visit(child, depth + 1) }
        }
        for root in roots { visit(root, 0) }
        // Sessions that only point at each other still get listed.
        for node in nodes { visit(node.id, 0) }
        return ordered
    }

    /// What a finished child session hands back, written for the parent's prompt.
    public static func resultSummary(
        childTitle: String, task: String?, reply: String?, changedFiles: [String], branch: String?,
        worktreePath: String?, fileLimit: Int = 40
    ) -> String {
        var lines = ["Result of the delegated session \"\(childTitle)\""]
        if let task = task?.trimmingCharacters(in: .whitespacesAndNewlines), !task.isEmpty {
            lines.append("Task: " + title(forTask: task, limit: 200))
        }
        if let branch {
            lines.append("Branch: \(branch)" + (worktreePath.map { " (work tree at \($0))" } ?? ""))
        }
        if changedFiles.isEmpty {
            lines.append("Changed files: none")
        } else {
            lines.append("Changed files (\(changedFiles.count)):")
            lines += changedFiles.prefix(fileLimit).map { "- " + $0 }
            if changedFiles.count > fileLimit { lines.append("- … and \(changedFiles.count - fileLimit) more") }
        }
        let reply = reply?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        lines.append("")
        if reply.isEmpty {
            lines.append("The session left no final reply.")
        } else {
            lines.append("Its final reply:")
            lines += reply.split(separator: "\n", omittingEmptySubsequences: false).map {
                $0.isEmpty ? ">" : "> " + $0
            }
        }
        return lines.joined(separator: "\n")
    }
}
