import FileSystemKit
import Foundation
import GitKit
import Observation

/// The other repositories of the workspace: each folder that is a git repository of its own has its
/// status followed here, and one repository at a time is the one the Changes panel works in.
@MainActor
@Observable
final class RepositoriesModel {
    /// Status by workspace folder, for the folders that are the root of a git work tree.
    private(set) var statuses: [URL: GitStatus] = [:]
    /// The workspace folder the Changes panel works in; nil is the project's own repository.
    private(set) var focus: URL?
    @ObservationIgnored private var watchers: [URL: Task<Void, Never>] = [:]

    /// How many changed files a status lists, ignored ones aside.
    static func changeCount(in status: GitStatus?) -> Int {
        status?.entries.filter { $0.kind != .ignored }.count ?? 0
    }

    /// Changed files in all the workspace's other repositories together.
    var changeCount: Int { statuses.values.reduce(0) { $0 + Self.changeCount(in: $1) } }

    func focus(on folder: URL?) {
        focus = folder.flatMap { statuses[$0] == nil ? nil : $0 }
    }

    /// Follows exactly these folders: reads the status of each that is a repository of its own and
    /// keeps it current as files change. Folders no longer given are forgotten.
    func follow(_ folders: [URL], git: GitClient, onChange: @escaping @MainActor (URL) -> Void) async {
        for (folder, watcher) in watchers where !folders.contains(folder) {
            watcher.cancel()
            watchers[folder] = nil
            statuses[folder] = nil
        }
        if let focus, !folders.contains(focus) { self.focus = nil }
        for folder in folders {
            guard await Self.isOwnRepository(folder, git: git) else {
                statuses[folder] = nil
                continue
            }
            await refresh(folder, git: git)
            onChange(folder)
            guard watchers[folder] == nil else { continue }
            watchers[folder] = Task { [weak self] in
                let watcher = FileWatcher(root: folder)
                defer { watcher.stop() }
                for await _ in watcher.events {
                    await self?.refresh(folder, git: git)
                    onChange(folder)
                }
            }
        }
        if let focus, statuses[focus] == nil { self.focus = nil }
    }

    func refresh(_ folder: URL, git: GitClient) async {
        let status = await git.status(at: folder)
        if statuses[folder] != status { statuses[folder] = status }
    }

    func stop() {
        watchers.values.forEach { $0.cancel() }
        watchers = [:]
    }

    /// A folder inside a larger repository is not one of its own: its files are that repository's,
    /// and git's paths would not be relative to it.
    private static func isOwnRepository(_ folder: URL, git: GitClient) async -> Bool {
        guard let top = try? await git.repositoryRoot(at: folder) else { return false }
        return top.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path
    }
}

extension ProjectModel {
    var repositories: RepositoriesModel { linked.repositories }

    /// The repository the Changes panel works in: the project's own, or the workspace folder in focus.
    var changesRoot: URL { repositories.focus ?? root }

    var changesStatus: GitStatus? {
        repositories.focus.flatMap { repositories.statuses[$0] } ?? (repositories.focus == nil ? gitStatus : nil)
    }

    /// Moves the Changes panel to another repository of the workspace; nil is the project's own.
    func focusChanges(on folder: URL?) {
        guard repositories.focus != folder else { return }
        changes.closeDiff()
        repositories.focus(on: folder)
    }

    /// Reads the status of the workspace's other repositories and marks their files in the explorer.
    func followWorkspaceRepositories() async {
        linked.onOpen = { [weak self] folder in self?.decorateWorkspaceTree(of: folder) }
        await repositories.follow(app.linkedFolders(of: root), git: app.git) { [weak self] folder in
            guard let self else { return }
            self.decorateWorkspaceTree(of: folder)
        }
    }

    /// Marks the changed files of a workspace folder in its tree, when the tree is open.
    func decorateWorkspaceTree(of folder: URL) {
        let status = repositories.statuses[folder]
        linked.trees[folder]?.decorations = status.map(TreeDecorations.init(status:)) ?? TreeDecorations()
    }

    /// After a git action: the status of the repository it ran in.
    func refreshChangesRepository() async {
        if let folder = repositories.focus {
            await repositories.refresh(folder, git: app.git)
        } else {
            await refreshGit()
        }
    }
}
