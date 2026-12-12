import FileSystemKit
import Foundation

// MARK: File operations

extension FileTreeModel {
    /// The folder new items go into: the selected folder, or the folder of the selected file.
    private func targetFolder(for url: URL?) -> URL {
        guard let url, let row = row(url) else { return root }
        let folder = row.node.isDirectory ? url : url.deletingLastPathComponent()
        // The root as the tree holds it, so that it is the root that gets re-read.
        return folder.path == rootPath ? root : URL(fileURLWithPath: folder.path, isDirectory: true)
    }

    /// Opens the field for a new file or folder at the top of the folder `url` is in (or is). Nothing is
    /// created until a name is confirmed.
    func beginCreating(isDirectory: Bool, near url: URL?) {
        let folder = targetFolder(for: url)
        renaming = nil
        isFolded = false
        if folder.path != rootPath, !isExpanded(folder) { setExpanded(folder, true) }
        draft = Draft(folder: folder, isDirectory: isDirectory)
    }

    /// How deep the new-item field sits: one level inside its folder.
    func draftDepth(_ draft: Draft) -> Int {
        draft.folder.path == rootPath ? 0 : (row(draft.folder)?.depth ?? -1) + 1
    }

    func plan(_ draft: Draft, for input: String) -> Result<NewItemPath.Plan, NewItemPath.Problem> {
        NewItemPath.plan(input, in: draft.folder, isDirectory: draft.isDirectory)
    }

    /// Creates what `input` names inside the draft's folder, missing folders included, and selects it.
    func create(_ draft: Draft, from input: String) throws -> NewItemPath.Plan {
        let plan = try plan(draft, for: input).get()
        try NewItemPath.create(plan)
        self.draft = nil
        reload(draft.folder.path)
        reveal(plan.target)
        return plan
    }

    /// Renames in place. Returns the new URL, or nil if the name is unchanged.
    func rename(_ url: URL, to name: String) throws -> URL? {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard name != url.lastPathComponent else { return nil }
        guard FileOperations.isValidName(name) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        try FileManager.default.moveItem(at: url, to: target)
        reload(url.deletingLastPathComponent().path)
        rebuild()
        return target
    }

    func duplicate(_ url: URL) throws {
        try FileManager.default.copyItem(at: url, to: FileOperations.duplicateURL(for: url))
        reload(url.deletingLastPathComponent().path)
        rebuild()
    }

    /// Moves to the Trash; nothing is ever deleted permanently.
    func trash(_ urls: [URL]) throws {
        for url in urls { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        refreshAll()
    }

    /// Moves `urls` into `folder`. Returns old→new pairs for the items that moved.
    func move(_ urls: [URL], into folder: URL) throws -> [(URL, URL)] {
        var moved: [(URL, URL)] = []
        for url in urls {
            let target = folder.appendingPathComponent(url.lastPathComponent)
            // Skip no-op moves and moving a folder into itself.
            guard target.path != url.path, !folder.path.hasPrefix(url.path + "/"), folder.path != url.path
            else { continue }
            try FileManager.default.moveItem(at: url, to: target)
            moved.append((url, target))
        }
        refreshAll()
        return moved
    }
}
