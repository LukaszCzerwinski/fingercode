import ClaudeBridge
import AppKit
import EditorKit
import FileSystemKit
import FingerCodeCore
import GitKit
import Observation
import SearchKit
import SwiftUI

struct EditorTab: Identifiable, Equatable {
    let document: EditorDocument
    /// A preview tab is reused by the next file you click, until you edit it or open it deliberately.
    var isPreview: Bool
    var id: UUID { document.id }

    static func == (lhs: EditorTab, rhs: EditorTab) -> Bool {
        lhs.document === rhs.document && lhs.isPreview == rhs.isPreview
    }
}

@MainActor
@Observable
final class EditorGroup: Identifiable {
    let id = UUID()
    var tabs: [EditorTab] = []
    var selectedID: UUID?

    var selected: EditorDocument? { tabs.first { $0.id == selectedID }?.document }
}

/// Everything one project window owns: the tree, open documents, editor groups, git state and the file index.
@MainActor
@Observable
final class ProjectModel {
    let root: URL
    let tree: FileTreeModel
    let app: AppModel

    var groups: [EditorGroup]
    var activeGroupID: UUID
    var splitAxis: Axis = .horizontal

    private(set) var gitStatus: GitStatus?
    private(set) var indexedFileCount: Int?
    var recentFiles: [String] = []
    /// What could not be done, for the window's alert. Set through `report`.
    var operationError: String?
    /// The selection last told to connected sessions, and the pending telling of a newer one.
    @ObservationIgnored var sharedSelection: IDESelection?
    @ObservationIgnored var selectionShare: Task<Void, Never>?

    /// Non-nil while the quick-open panel is showing.
    var quickOpen: QuickOpenMode?
    /// Counts the switcher's shortcut pressed again while the switcher is showing.
    var switcherNudges = 0
    /// Non-nil while the Delegate sheet is showing.
    var delegation: DelegationDraft?
    /// The field with the keyboard when it has a use for ⌘Return of its own; nil otherwise. A button's
    /// shortcut acts in the whole window, before the field with focus sees the key: without this, ⌘Return
    /// in a written prompt would commit, or accept a change the prompt argues against.
    var commandReturnField: CommandReturnField?
    let changes = ChangesModel()
    let sidebar = SidebarModel()

    let index = FileIndex()
    /// The MCP servers of this project's sessions, as the CLI reports them.
    let mcp = MCPModel()
    /// The folders linked into this workspace, as the explorer and the searches use them.
    let linked = LinkedFoldersModel()
    /// Whether this window is its workspace's window, rather than one folder of it opened on its own.
    var isWorkspaceWindow = true
    /// The window showing the project, to bring it forward.
    @ObservationIgnored weak var window: NSWindow?
    private var watcher: FileWatcher?
    private var reindexTask: Task<Void, Never>?
    private var indexGeneration = 0

    init(root: URL, app: AppModel) {
        self.root = root
        self.app = app
        tree = FileTreeModel(root: root)
        sessions = SessionsModel(root: root, app: app)
        navigator = NavigatorModel(root: root)
        let first = EditorGroup()
        groups = [first]
        activeGroupID = first.id
        settings = ProjectSettings.load(from: root)
        restoreWorkspace()
        connectSessionsToNavigator()
        languages.follow(self)
    }

    /// Language servers for the open documents, and the problems they report.
    let languages = LanguageServices()
    /// What this project sets differently from the app's Settings; saved in the project when changed.
    var settings = ProjectSettings() {
        didSet { if settings != oldValue { saveSettings() } }
    }
    var isShowingSettings = false
    /// Claude sessions and shell terminals of this window.
    let sessions: SessionsModel
    /// Session history and the conversation reader.
    let navigator: NavigatorModel

    // MARK: Workspace state

    let stateStore = WorkspaceStateStore()
    var savedState: WorkspaceState?
    /// The sessions of this window, kept apart from its layout (see `SessionLedger`).
    let ledgerStore = SessionLedgerStore()
    @ObservationIgnored var savedLedger: SessionLedger?

    var activeGroup: EditorGroup { groups.first { $0.id == activeGroupID } ?? groups[0] }
    var activeDocument: EditorDocument? { activeGroup.selected }
    var openDocuments: [EditorDocument] {
        var seen = Set<UUID>()
        return groups.flatMap(\.tabs).map(\.document).filter { seen.insert($0.id).inserted }
    }
    var hasUnsavedChanges: Bool { openDocuments.contains { $0.isDirty } }

    // MARK: Lifecycle

    /// Runs for the life of the window: initial load, then reacts to file-system changes.
    func run() async {
        async let status: Void = refreshGit()
        async let files: Void = reindex()
        _ = await (status, files)
        for file in app.takeFilesToOpen(in: root) { open(file) }

        let watcher = FileWatcher(root: root)
        self.watcher = watcher
        // Save the layout every few seconds, so a crash loses almost nothing.
        let autosave = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                persistWorkspace()
            }
        }
        defer {
            autosave.cancel()
            persistWorkspace()
            watcher.stop()
            self.watcher = nil
            linked.stop()
        }
        for await batch in watcher.events {
            await handle(changedPaths: batch)
        }
    }

    private func handle(changedPaths paths: [String]) async {
        let gitDirectory = root.path + "/.git/"
        let workTreePaths = paths.filter { !$0.hasPrefix(gitDirectory) }
        if !workTreePaths.isEmpty {
            tree.refresh(changedPaths: workTreePaths)
            let changed = Set(workTreePaths)
            for document in openDocuments where changed.contains(document.url.path) {
                await document.checkDisk()
            }
            scheduleReindex()
        }
        await refreshGit()
    }

    func refreshGit() async {
        guard app.environment != nil else { return }
        let status = await app.git.status(at: root)
        gitStatus = status
        tree.decorations = status.map(TreeDecorations.init(status:)) ?? TreeDecorations()
        for document in openDocuments { await loadCommittedText(for: document) }
    }

    private func scheduleReindex() {
        reindexTask?.cancel()
        reindexTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await reindex()
        }
    }

    private func reindex() async {
        indexGeneration += 1
        let generation = indexGeneration
        let root = root
        let git = app.environment != nil ? app.git : nil
        let paths = await Task.detached(priority: .utility) { () -> [String] in
            if let git, let listed = await git.listFiles(at: root) { return listed }
            return ProjectFileLister.walk(root)
        }.value
        // A slower, older listing must not overwrite a newer one.
        guard generation == indexGeneration else { return }
        await index.replace(with: paths)
        indexedFileCount = paths.count
    }

    // MARK: Opening and closing

    func open(_ url: URL, preview: Bool = false, line: Int? = nil, column: Int? = nil) {
        let group = activeGroup
        let document = openDocuments.first { $0.url.path == url.path } ?? makeDocument(url)
        if let existing = group.tabs.firstIndex(where: { $0.id == document.id }) {
            if !preview { group.tabs[existing].isPreview = false }
        } else if preview, let slot = group.tabs.firstIndex(where: \.isPreview) {
            group.tabs[slot] = EditorTab(document: document, isPreview: true)
        } else {
            let insertAt = group.tabs.firstIndex { $0.id == group.selectedID }.map { $0 + 1 } ?? group.tabs.count
            group.tabs.insert(EditorTab(document: document, isPreview: preview), at: insertAt)
        }
        group.selectedID = document.id
        if !preview { document.wantsFocus = true }
        if let line { document.jump(toLine: line, column: column ?? 1) }
        noteRecent(url)
        revealEditor()
    }

    /// A document for a file. One about to be shown is read at once when it is small; the tabs of a
    /// restored window are read in the background, since only one of them is looked at.
    func makeDocument(_ url: URL, shownNow: Bool = true) -> EditorDocument {
        let document = EditorDocument(url: url)
        let isLoaded = shownNow && document.loadIfSmall()
        Task {
            if !isLoaded { await document.load() }
            await loadCommittedText(for: document)
        }
        return document
    }

    private func noteRecent(_ url: URL) {
        // The recent files are the project's own: the list is matched against the project's file index.
        guard tree.contains(url) else { return }
        let relative = tree.relativePath(of: url)
        guard recentFiles.first != relative else { return }
        recentFiles.removeAll { $0 == relative }
        recentFiles.insert(relative, at: 0)
        if recentFiles.count > 50 { recentFiles.removeLast() }
    }

    func select(_ tab: EditorTab, in group: EditorGroup) {
        group.selectedID = tab.id
        activeGroupID = group.id
    }

    func activate(_ group: EditorGroup) { activeGroupID = group.id }

    // MARK: Splits and tab moves

    /// Opens the active document in a new group beside the current one.
    func splitActiveGroup() {
        guard let document = activeDocument, let position = groups.firstIndex(where: { $0 === activeGroup })
        else { return }
        let group = EditorGroup()
        group.tabs = [EditorTab(document: document, isPreview: false)]
        group.selectedID = document.id
        groups.insert(group, at: position + 1)
        activeGroupID = group.id
    }

    /// Moves a tab from `originID` to `index` in `destination` (the same group reorders).
    func moveTab(_ tabID: UUID, from originID: UUID, to destination: EditorGroup, at index: Int?) {
        guard let origin = groups.first(where: { $0.id == originID }),
            let from = origin.tabs.firstIndex(where: { $0.id == tabID })
        else { return }
        var tab = origin.tabs[from]
        tab.isPreview = false
        if origin === destination {
            var target = min(index ?? destination.tabs.count, destination.tabs.count)
            destination.tabs.remove(at: from)
            if target > from { target -= 1 }
            destination.tabs.insert(tab, at: min(target, destination.tabs.count))
        } else {
            if !destination.tabs.contains(where: { $0.id == tabID }) {
                destination.tabs.insert(tab, at: min(index ?? destination.tabs.count, destination.tabs.count))
            }
            remove(tab, from: origin)
        }
        destination.selectedID = tabID
        activeGroupID = destination.id
    }

    // MARK: Explorer actions (errors surface in one place)

    func rename(_ url: URL, to name: String) {
        perform {
            if let target = try tree.rename(url, to: name) {
                retarget(from: url, to: target)
                tree.reveal(target)
            }
        }
    }

    func move(_ urls: [URL], into folder: URL) {
        perform {
            for (old, new) in try tree.move(urls, into: folder) { retarget(from: old, to: new) }
        }
    }

    /// Keeps open documents attached to files that were renamed or moved inside FingerCode.
    private func retarget(from old: URL, to new: URL) {
        for document in openDocuments {
            let path = document.url.path
            if path == old.path {
                document.retarget(to: new)
            } else if path.hasPrefix(old.path + "/") {
                document.retarget(to: URL(fileURLWithPath: new.path + path.dropFirst(old.path.count)))
            }
        }
    }

}

extension ProjectModel {
    func closeActiveTab() {
        let group = activeGroup
        if let tab = group.tabs.first(where: { $0.id == group.selectedID }) { close(tab, in: group) }
    }

    /// ⌘W: closes whatever has focus, a session tab or an editor tab.
    func closeFocusedTab() {
        if let tab = sessions.focusedTab { sessions.close(tab) } else { closeActiveTab() }
    }

    func revealActiveFileInTree() {
        if let document = activeDocument { tree.reveal(document.url) }
    }
}

extension ProjectModel {
    // MARK: Saving

    func saveActive() {
        guard let document = activeDocument else { return }
        pin(document)
        Task { await document.save() }
    }

    func saveAll() {
        Task { await saveAllAndWait() }
    }

    /// Saves every unsaved document; returns true when nothing is left unsaved.
    func saveAllAndWait() async -> Bool {
        for document in openDocuments where document.isDirty { await document.save() }
        return !hasUnsavedChanges
    }

    var unsavedDocumentNames: [String] { openDocuments.filter(\.isDirty).map(\.name) }
}
