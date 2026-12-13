import AppKit
import ClaudeBridge
import FingerCodeCore
import GitKit
import Observation
import TerminalKit

/// App-wide state shared by every window: recent projects and the detected toolchain.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    /// Folders asked for from outside the app, waiting for a window to open them.
    private(set) var openRequests: [URL] = []
    private var filesToOpen: [String: [URL]] = [:]
    private(set) var recents: [RecentProject] = []
    private(set) var environment: ShellEnvironment?
    private(set) var tools: [ToolStatus] = []
    private(set) var isProbing = false
    /// What the installed tools said they still need, as of the last time they were asked. They are
    /// asked from the Set Up Tools window only: the GitHub CLI answers by trying its token on GitHub.
    private(set) var toolAttention: [ToolStatus.Kind: ToolAttention] = [:]
    /// Installing and setting up those tools, at the user's word.
    let toolSetup = ToolSetupModel()
    /// What the installed Claude Code offers, read from the CLI itself, and what its last update brought.
    let claudeCode = ClaudeCodeModel()

    /// Open project windows, so quitting can check all of them for unsaved work.
    private var projects: [WeakProject] = []

    func register(_ project: ProjectModel) {
        projects.removeAll { $0.value == nil }
        projects.append(WeakProject(value: project))
        for folder in foldersToReveal.removeValue(forKey: project.root.path) ?? [] {
            project.reveal(URL(fileURLWithPath: folder, isDirectory: true))
        }
        if let pending = pendingReveal, pending.project == project.root.path {
            pendingReveal = nil
            project.sessions.reveal(tabID: pending.tab)
        }
    }

    var openProjects: [ProjectModel] { projects.compactMap(\.value) }
    var projectsWithUnsavedChanges: [ProjectModel] { openProjects.filter(\.hasUnsavedChanges) }

    /// Which window currently shows each project path. State restoration racing with an open request
    /// can create two windows for one folder; the second one to appear gives way.
    private var windowOwners: [String: UUID] = [:]

    /// Returns false when another window already shows `path`.
    func claim(_ path: String, for window: UUID) -> Bool {
        if let owner = windowOwners[path], owner != window { return false }
        windowOwners[path] = window
        return true
    }

    func release(_ path: String, from window: UUID) {
        if windowOwners[path] == window { windowOwners[path] = nil }
    }

    /// How Claude sessions report to this app; nil when the event channel could not be set up, in which
    /// case sessions run without live status.
    private(set) var bridge: ClaudeLaunch.Bridge?
    static let bridgeSettingKey = "useSessionBridge"

    /// What new sessions are started with: the bridge, unless the user turned it off. Without it a
    /// session reports only what its terminal does (working, idle, waiting), with no reasons or events.
    /// A Claude Code older than the bridge needs runs as a plain terminal (see `docs/adr/0003`).
    var sessionBridge: ClaudeLaunch.Bridge? {
        guard claudeCode.supportsBridge else { return nil }
        return UserDefaults.standard.object(forKey: Self.bridgeSettingKey) as? Bool ?? true ? bridge : nil
    }

    /// The bridge for a session in `project`, with the status line relay unless the user turned that off.
    func sessionBridge(for project: URL) -> ClaudeLaunch.Bridge? {
        guard var bridge = sessionBridge else { return nil }
        if UsageModel.relaysStatusLine, let hookHelper {
            bridge.statusLine = StatusLineRelay.configuration(
                helper: hookHelper, project: project, claudeDirectory: claudeDirectory)
        }
        return bridge
    }

    /// Claude Code's data folder: `CLAUDE_CONFIG_DIR` from the user's shell, or `~/.claude`.
    var claudeDirectory: URL {
        guard let path = environment?.variables["CLAUDE_CONFIG_DIR"], !path.isEmpty else {
            return TranscriptStore().claudeDirectory
        }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }
    private var eventServer: EventServer?
    private var hookHelper: URL?
    let notifier = SessionNotifier()
    let usage = UsageModel()
    /// A tab to show once its project window exists (the user clicked a notification).
    var pendingReveal: (project: String, tab: UUID)?
    /// Workspace folders to show in a window that is still opening, by the window's folder.
    var foldersToReveal: [String: [String]] = [:]
    /// Project window roots, the one used last first, so the switcher can lead back to where the user was.
    @ObservationIgnored var activeWindows: [String] = []

    /// Tags and links of projects, shared by every window.
    private(set) var profiles = ProjectProfiles.load(from: AppModel.profilesFile)
    private static let profilesFile = AppInfo.supportDirectory.appendingPathComponent("projects.json")
    /// The open project a new project was asked for from, whose workspace the new one may join.
    var newProjectCompanion: URL?
    /// Named workspaces: the larger projects that folders are grouped into.
    private(set) var workspaces = Workspaces.load(from: AppModel.workspacesFile)
    private static let workspacesFile = AppInfo.supportDirectory.appendingPathComponent("workspace-list.json")

    private var store: RecentProjects
    private let recentsFile = AppInfo.supportDirectory.appendingPathComponent("recent-projects.json")

    init() {
        store = RecentProjects.load(from: recentsFile)
        toolSetup.app = self
        publishRecents()
        startBridge()
        notifier.start()
        notifier.onOpen = { [weak self] project, tab in self?.reveal(tab: tab, inProject: project) }
        Task { [weak self] in
            await self?.refreshEnvironment()
            // Lock files of a FingerCode that crashed would otherwise stay in Claude Code's /ide list.
            if let folder = self?.claudeDirectory {
                IDELockFile.removeStale(in: IDELockFile.directory(claudeDirectory: folder), ideNamePrefix: AppInfo.name)
            }
            self?.usage.startRefreshing { [weak self] in self?.claudeDirectory ?? TranscriptStore().claudeDirectory }
        }
        claudeCode.onRead = { [weak self] in self?.writeBridgePlugin() }
        watchClaudeCode()
    }

    /// Starts the event socket and writes the bridge plugin into FingerCode's own folder.
    private func startBridge() {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/fingercode-hook")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            Log.app.error("The hook helper is missing from the app bundle; sessions will have no live status.")
            return
        }
        let name = "events-\(ProcessInfo.processInfo.processIdentifier).sock"
        // Socket paths are limited to about 100 bytes; fall back to the per-user temporary folder.
        let folders = [
            AppInfo.supportDirectory.appendingPathComponent("run", isDirectory: true),
            FileManager.default.temporaryDirectory.appendingPathComponent(AppInfo.bundleIdentifier, isDirectory: true),
        ]
        do {
            guard
                let server = folders.lazy.compactMap({ folder -> EventServer? in
                    Self.removeStaleSockets(in: folder)
                    return try? EventServer(directory: folder, name: name)
                }).first
            else {
                Log.app.error("Could not open the event socket; sessions will have no live status.")
                return
            }
            let plugin = try BridgePlugin.install(
                in: AppInfo.supportDirectory.appendingPathComponent("bridge", isDirectory: true), helper: helper,
                version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")
            eventServer = server
            hookHelper = helper
            bridge = ClaudeLaunch.Bridge(pluginDirectory: plugin, eventSocket: server.socketPath)
            Task { [weak self] in
                for await event in server.events { self?.route(event) }
            }
            Task { [weak self] in
                // Never left hanging: a request no session takes is passed back to Claude Code.
                for await request in server.requests where self?.route(request) != true {
                    request.reply.release()
                }
            }
        } catch {
            Log.app.error("Could not write the bridge plugin: \(error.localizedDescription)")
        }
    }

    /// Sockets left behind by an instance that crashed.
    private static func removeStaleSockets(in folder: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "sock" {
            let digits = file.deletingPathExtension().lastPathComponent.dropFirst("events-".count)
            guard let pid = Int32(digits), kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func route(_ event: HookEvent) {
        if let status = event.status { usage.receive(status) }
        // A finished turn has just added to the transcripts the local figures are read from.
        if event.name == "Stop" { usage.refreshLocal(claudeDirectory: claudeDirectory) }
        guard let tabID = event.tabID else { return }
        for project in openProjects where project.sessions.receive(event, forTab: tabID) { return }
    }

    /// Hands a waiting hook to the session it belongs to. False when no open window has that session.
    private func route(_ request: HookRequest) -> Bool {
        guard let tabID = request.event.tabID else { return false }
        return openProjects.contains { $0.sessions.receive(request, forTab: tabID) }
    }

    func stopBridge() {
        eventServer?.stop()
    }

    /// Re-reads the login-shell environment and re-detects claude, git and gh.
    func refreshEnvironment() async {
        guard !isProbing else { return }
        isProbing = true
        defer { isProbing = false }
        let captured = await ShellEnvironment.capture()
        environment = captured
        // `claudeExecutablePath`: use this executable instead of the `claude` found on PATH.
        var overrides: [ToolStatus.Kind: String] = [:]
        if let path = UserDefaults.standard.string(forKey: "claudeExecutablePath"), !path.isEmpty {
            overrides[.claude] = (path as NSString).expandingTildeInPath
        }
        tools = await ToolchainProbe.probe(in: captured, overrides: overrides)
        // What is known about a tool that is gone is no longer true.
        toolAttention = toolAttention.filter { tool($0.key)?.isInstalled == true }
        writeBridgePlugin()
        // Not waited for: sessions can start while the CLI is being asked what it offers.
        Task { await readClaudeCode() }
    }

    /// Asks the tools found whether an account is signed in and git has an identity.
    func checkToolSetup() async {
        guard let environment else { return }
        toolAttention = await ToolchainProbe.attention(for: tools, in: environment)
    }

    /// Writes the plugin again once the installed Claude Code is known, so that events only a newer one
    /// sends are asked for. Sessions already running keep what they started with.
    private func writeBridgePlugin() {
        guard let hookHelper, bridge != nil else { return }
        _ = try? BridgePlugin.install(
            in: AppInfo.supportDirectory.appendingPathComponent("bridge", isDirectory: true), helper: hookHelper,
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            cliVersion: tool(.claude)?.version, knownEvents: knownHookEvents)
    }

    /// Folders open as projects. A file opens in the project window that holds it; when none does, its
    /// folder opens as a project and shows the file.
    func requestOpen(_ urls: [URL]) {
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                openRequests.append(url.asProjectURL)
                continue
            }
            // The real path: standardising alone turns /private/tmp into /tmp, which matches no project.
            let file = URL(fileURLWithPath: url.asProjectURL.path, isDirectory: false)
            let holders = openProjects.filter { file.path.hasPrefix($0.root.path + "/") }
            if let project = holders.max(by: { $0.root.path.count < $1.root.path.count }) {
                project.open(file)
                project.bringWindowToFront()
                // An open event on a running app also brings up the Welcome window; the file has a home.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(WindowID.welcome) == true }?.close()
                }
            } else {
                let folder = file.deletingLastPathComponent().asProjectURL
                filesToOpen[folder.path, default: []].append(file)
                openRequests.append(folder)
            }
        }
    }

    /// The files a project window was opened for, handed over once.
    func takeFilesToOpen(in root: URL) -> [URL] {
        filesToOpen.removeValue(forKey: root.path) ?? []
    }

    func takeOpenRequests() -> [URL] {
        defer { openRequests = [] }
        return openRequests
    }

    /// Every git command the app ran, for the Git Output panel. Kept in memory only.
    @ObservationIgnored let gitLog = GitCommandLog()

    func chooseFolder(message: String = "Choose a project folder", prompt: String = "Open") -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = message
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Several folders at once (⌘-click or Shift-click in the panel). Empty when cancelled.
    func chooseFolders(message: String, prompt: String) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = message
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.urls : []
    }

    func noteOpened(_ url: URL) {
        store.noteOpened(url)
        persist()
    }

    func forget(_ project: RecentProject) {
        store.remove(project.url)
        persist()
    }

    private func persist() {
        publishRecents()
        do { try store.save(to: recentsFile) } catch {
            Log.app.error("Could not save recent projects: \(error.localizedDescription)")
        }
    }

    func saveWorkspaces(_ next: Workspaces) {
        workspaces = next
        do { try next.save(to: Self.workspacesFile) } catch {
            Log.app.error("Could not save workspaces: \(error.localizedDescription)")
        }
    }

    func saveProfiles(_ next: ProjectProfiles) {
        profiles = next
        do { try next.save(to: Self.profilesFile) } catch {
            Log.app.error("Could not save project profiles: \(error.localizedDescription)")
        }
    }

    private func publishRecents() {
        recents = store.items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }
}

private struct WeakProject {
    weak var value: ProjectModel?
}

/// The "save before closing?" question, shared by closing a window and quitting.
@MainActor
enum UnsavedChangesPrompt {
    enum Choice { case save, discard, cancel }

    static func ask(about names: [String], closing what: String) -> Choice {
        let alert = NSAlert()
        alert.messageText =
            names.count == 1
            ? "Save changes to \(names[0]) before \(what)?"
            : "Save changes to \(names.count) files before \(what)?"
        alert.informativeText =
            names.count == 1
            ? "Your changes will be lost if you don't save them."
            : names.prefix(8).joined(separator: "\n") + (names.count > 8 ? "\n…" : "")
        alert.addButton(withTitle: names.count == 1 ? "Save" : "Save All")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }
}
