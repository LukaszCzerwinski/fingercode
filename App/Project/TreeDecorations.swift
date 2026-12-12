import DesignSystem
import GitKit
import SwiftUI

/// Git state projected onto the file tree: a badge per changed file, a tint for folders containing changes,
/// and the set of ignored paths.
struct TreeDecorations: Sendable, Equatable {
    enum Badge: String, Sendable {
        case modified = "M"
        case added = "A"
        case deleted = "D"
        case renamed = "R"
        case untracked = "U"
        case conflict = "!"

        var color: Color {
            switch self {
            case .modified, .renamed: Palette.accent
            case .added, .untracked: Palette.success
            case .deleted: Palette.error
            case .conflict: Palette.needsInput
            }
        }

        var accessibilityName: String {
            switch self {
            case .modified: "modified"
            case .added: "added"
            case .deleted: "deleted"
            case .renamed: "renamed"
            case .untracked: "untracked"
            case .conflict: "has conflicts"
            }
        }
    }

    private(set) var badges: [String: Badge] = [:]
    private(set) var changedFolders: Set<String> = []
    private(set) var ignored: Set<String> = []

    init() {}

    init(status: GitStatus) {
        for entry in status.entries {
            let path = entry.path.hasSuffix("/") ? String(entry.path.dropLast()) : entry.path
            switch entry.kind {
            case .ignored:
                ignored.insert(path)
                continue
            case .untracked: badges[path] = .untracked
            case .unmerged: badges[path] = .conflict
            case .renamed: badges[path] = .renamed
            case .changed:
                let state = entry.worktree != "." ? entry.worktree : entry.index
                badges[path] = state == "A" ? .added : state == "D" ? .deleted : .modified
            }
            var folder = path[...]
            while let slash = folder.lastIndex(of: "/") {
                folder = folder[..<slash]
                if !changedFolders.insert(String(folder)).inserted { break }
            }
        }
    }
}
