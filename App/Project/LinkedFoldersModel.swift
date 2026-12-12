import FileSystemKit
import Foundation
import GitKit
import Observation
import SearchKit

/// A file of a folder linked into this project's workspace.
struct LinkedFile: Identifiable, Equatable {
    let folder: URL
    let result: QuickOpenResult
    var url: URL { folder.appendingPathComponent(result.path) }
    var id: String { url.path }
}

/// The folders linked to a project, as this window shows them: a file tree for each one that is open in
/// the explorer, and a file index for searching them. Nothing is read for a folder until it is used.
@MainActor
@Observable
final class LinkedFoldersModel {
    private(set) var trees: [URL: FileTreeModel] = [:]
    /// The git repositories among the folders, and which one the Changes panel works in.
    let repositories = RepositoriesModel()
    /// The scripts of the project's and the workspace's `package.json` files.
    let scripts = ScriptsModel()
    /// Called when a folder's tree opens, for the owner to mark its changed files.
    @ObservationIgnored var onOpen: ((URL) -> Void)?
    @ObservationIgnored private var watchers: [URL: Task<Void, Never>] = [:]
    @ObservationIgnored private var indexes: [URL: (index: FileIndex, listed: Date)] = [:]

    func isOpen(_ folder: URL) -> Bool { trees[folder] != nil }

    /// Opens or closes a folder in the explorer. An open folder follows changes on disk.
    func toggle(_ folder: URL) {
        if trees[folder] != nil { return close(folder) }
        let tree = FileTreeModel(root: folder)
        trees[folder] = tree
        onOpen?(folder)
        watchers[folder] = Task { [weak self] in
            let watcher = FileWatcher(root: folder)
            defer { watcher.stop() }
            let gitDirectory = folder.path + "/.git/"
            for await batch in watcher.events {
                let changed = batch.filter { !$0.hasPrefix(gitDirectory) }
                guard !changed.isEmpty else { continue }
                tree.refresh(changedPaths: changed)
                self?.indexes[folder] = nil
            }
        }
    }

    private func close(_ folder: URL) {
        watchers.removeValue(forKey: folder)?.cancel()
        trees[folder] = nil
    }

    /// Forgets folders that are no longer linked.
    func keep(only folders: [URL]) {
        for folder in trees.keys where !folders.contains(folder) { close(folder) }
        indexes = indexes.filter { folders.contains($0.key) }
    }

    /// Files of the linked folders that match, best first within each folder. A folder is listed the
    /// first time it is searched and again when the listing is older than half a minute.
    func search(_ query: String, in folders: [URL], git: GitClient?, limit: Int) async -> [LinkedFile] {
        guard !query.isEmpty else { return [] }
        var found: [LinkedFile] = []
        for folder in folders {
            let index: FileIndex
            if let known = indexes[folder], known.listed.timeIntervalSinceNow > -30 {
                index = known.index
            } else {
                index = FileIndex()
                let paths = await Task.detached(priority: .utility) { () -> [String] in
                    if let git, let listed = await git.listFiles(at: folder) { return listed }
                    return ProjectFileLister.walk(folder)
                }.value
                await index.replace(with: paths)
                indexes[folder] = (index, Date())
            }
            found += await index.search(query, limit: limit).map { LinkedFile(folder: folder, result: $0) }
            if Task.isCancelled { return [] }
        }
        return found
    }

    func stop() {
        repositories.stop()
        for folder in Array(trees.keys) { close(folder) }
    }
}
