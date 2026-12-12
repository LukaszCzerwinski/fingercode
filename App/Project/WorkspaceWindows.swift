import ClaudeBridge
import FingerCodeCore
import SwiftUI

/// A workspace is worked on in one window: its folders side by side in the explorer, its sessions in one
/// list, each session able to work in all of them. Opening any folder of a workspace leads to that window;
/// a folder gets a window of its own only when asked for ("Open Alone").
extension AppModel {
    /// Notes that a project window was brought forward, for the switcher's order.
    func noteActive(_ root: URL) {
        activeWindows.removeAll { $0 == root.path }
        activeWindows.insert(root.path, at: 0)
    }

    /// The folder whose window shows `folder`. For a folder of a workspace that is the workspace's window
    /// that is open, else the workspace's home folder; for any other folder, the folder itself.
    func windowRoot(for folder: URL) -> URL {
        let path = folder.asProjectURL.path
        guard let workspace = workspaces.workspace(containing: path) else {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let shown = Set(openProjects.filter(\.isWorkspaceWindow).map(\.root.path))
        let root =
            workspace.folders.first(where: shown.contains)
            ?? workspace.home { FileManager.default.fileExists(atPath: $0) } ?? path
        return URL(fileURLWithPath: root, isDirectory: true)
    }

    /// Opens the window that shows each folder, once per window, and shows the folders in it.
    func openInWorkspaceWindows(_ folders: [URL], using openWindow: OpenWindowAction) {
        var roots: [String] = []
        for folder in folders {
            let root = windowRoot(for: folder).path
            let path = folder.asProjectURL.path
            if path != root { reveal(URL(fileURLWithPath: path, isDirectory: true), inWindowOf: root) }
            if !roots.contains(root) { roots.append(root) }
        }
        for root in roots {
            openWindow(id: WindowID.project, value: root)
            openProjects.first { $0.root.path == root }?.bringWindowToFront()
        }
    }

    /// Shows a workspace folder in the window of `root`: now if that window is open, else once it is.
    private func reveal(_ folder: URL, inWindowOf root: String) {
        if let project = openProjects.first(where: { $0.root.path == root }) {
            project.reveal(folder)
        } else {
            foldersToReveal[root, default: []].append(folder.path)
        }
    }

    /// Lets a session in a workspace read every folder's CLAUDE.md and tells it what the workspace is,
    /// unless the user turned that off.
    func shareWorkspace(of project: URL, with options: inout ClaudeLaunch.Options, workingIn directory: URL) {
        guard Preferences.sharesWorkspaceWithSessions, !options.additionalDirectories.isEmpty else { return }
        options.loadsAdditionalMemory = true
        options.appendedSystemPrompt = workspaceBriefing(for: project, workingDirectory: directory)
    }

    /// What a session started in `project`'s window is told about the workspace; nil outside one.
    func workspaceBriefing(for project: URL, workingDirectory: URL) -> String? {
        let others = linkedFolders(of: project)
        guard !others.isEmpty else { return nil }
        let workspace = workspace(of: project)
        let folders =
            workspace?.folders.filter { FileManager.default.fileExists(atPath: $0) }
            ?? ([project] + others).map(\.path)
        return WorkspaceBriefing.text(
            workspace: workspace?.name ?? project.lastPathComponent, labels: workspace?.projectLabels ?? [:],
            folders: folders, workingDirectory: workingDirectory.path)
    }
}

extension ProjectModel {
    /// What the window is called: its workspace's name, or the folder's for a folder on its own.
    var windowName: String {
        guard isWorkspaceWindow, let workspace = app.workspace(of: root) else { return root.lastPathComponent }
        return workspace.name
    }

    /// The workspace's folders, this window's own first, as the explorer lists them.
    var workspaceFolders: [URL] { [root] + app.linkedFolders(of: root) }

    /// Brings a folder of the workspace into view: its files shown in the explorer.
    func reveal(_ folder: URL) {
        let folder = folder.asProjectURL
        if folder.path == root.path {
            tree.isFolded = false
        } else if let linkedFolder = app.linkedFolders(of: root).first(where: { $0.path == folder.path }),
            !linked.isOpen(linkedFolder)
        {
            linked.toggle(linkedFolder)
        }
        bringWindowToFront()
    }

    /// A workspace's window shows all its folders from the start.
    func showAllWorkspaceFolders() {
        for folder in app.linkedFolders(of: root) where !linked.isOpen(folder) { linked.toggle(folder) }
    }
}
