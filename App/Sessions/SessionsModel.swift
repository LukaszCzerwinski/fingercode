import os
import AppKit
import ClaudeBridge
import DesignSystem
import EditorKit
import FingerCodeCore
import Observation
import TerminalKit

/// The Claude sessions and shell terminals of one project window.
@MainActor
@Observable
final class SessionsModel {
    private(set) var claudeTabs: [SessionTab] = []
    private(set) var shellTabs: [SessionTab] = []
    var activeClaudeID: SessionTab.ID?
    var activeShellID: SessionTab.ID?
    var panels = WorkspaceState.Panels()
    private(set) var launchError: String?
    /// The sheet that brings in Claude Code's saved conversations is open.
    var isImporting = false

    @ObservationIgnored let root: URL
    @ObservationIgnored let app: AppModel
    @ObservationIgnored var openFile: ((URL, Int?, Int?) -> Void)?
    /// Whether the history view currently covers the live sessions.
    @ObservationIgnored var isCoveredByHistory: (SessionTab) -> Bool = { _ in false }
    /// Whether the Navigator is showing this session's own conversation in place of its terminal.
    @ObservationIgnored var isShownAsConversation: (SessionTab) -> Bool = { _ in false }
    /// What the editor has selected now, for a session that has just connected to it.
    @ObservationIgnored var currentSelection: () -> IDESelection? = { nil }
    /// Problems reported by language servers, as Claude Code's IDE protocol wants them.
    @ObservationIgnored var diagnosticsJSON: (String?) -> String = { _ in "[]" }
    /// What this project sets differently from the app's Settings.
    @ObservationIgnored var projectSettings: () -> ProjectSettings = { ProjectSettings() }
    /// Called when the list of sessions, or what is kept about one, has changed: the ledger is written.
    @ObservationIgnored var onSessionsChange: (() -> Void)?
    @ObservationIgnored private var claudeCounter = 0
    @ObservationIgnored private var isSaveScheduled = false
    @ObservationIgnored private var shellCounter = 0

    /// Classic keeps the conversation in the terminal's own scrollback, which is what our search and
    /// copy work on; see docs/adr/0006-claude-renderer.md.
    /// The choice in Settings applies to sessions started after it is made.
    var renderer: ClaudeRenderer { Preferences.renderer }

    init(root: URL, app: AppModel) {
        self.root = root
        self.app = app
    }

    var activeClaude: SessionTab? { claudeTabs.first { $0.id == activeClaudeID } }
    var activeShell: SessionTab? { shellTabs.first { $0.id == activeShellID } }
    var claude: ToolStatus? { app.tool(.claude) }
    var isEnvironmentReady: Bool { app.environment != nil }

    /// The tab whose terminal has keyboard focus, if any.
    var focusedTab: SessionTab? {
        (claudeTabs + shellTabs).first { $0.terminal?.isFocused ?? false }
    }

    private var theme: TerminalTheme {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return TerminalTheme(variant: isDark ? .dark : .light)
    }

    private var font: NSFont { TerminalFont.standard }

    func appearanceChanged() {
        for tab in claudeTabs + shellTabs { tab.terminal?.apply(theme: theme, font: font) }
    }

    private func makeTerminal(id: UUID) -> TerminalSession {
        let terminal = TerminalSession(id: id, theme: theme, font: font)
        terminal.onOpenFile = { [weak self] target in self?.openFile?(target.url, target.line, target.column) }
        return terminal
    }

    // MARK: Claude sessions

    /// Starts a new Claude Code session in a new tab.
    func newClaudeSession() {
        startClaudeSession()
    }

    /// Starts a session in a folder of the workspace: Claude Code runs there, with that folder's own
    /// CLAUDE.md, settings and history, and may also work in the rest of the workspace.
    func newClaudeSession(in folder: URL) {
        guard folder.path != root.path else { return newClaudeSession() }
        startClaudeSession(lineage: SessionLineage(folderPath: folder.path))
    }

    /// Starts a session, optionally with a first prompt, a model, a permission mode, and a lineage that
    /// says who delegated it and which work tree it runs in. `inBackground` leaves the current tab showing.
    @discardableResult
    func startClaudeSession(
        title: String? = nil, lineage: SessionLineage? = nil, options: ClaudeLaunch.Options = .init(),
        inBackground: Bool = false
    ) -> SessionTab? {
        panels.claudeVisible = true
        guard let environment = app.environment, let executable = claude?.path else {
            launchError =
                app.environment == nil
                ? "Still reading your shell environment. Try again in a moment."
                : "Claude Code was not found on your PATH."
            return nil
        }
        launchError = nil
        claudeCounter += 1
        let sessionID = UUID()
        let tab = SessionTab(
            kind: .claude(sessionID: sessionID), fallbackTitle: title ?? "Session \(claudeCounter)", lineage: lineage)
        watch(tab)
        let terminal = makeTerminal(id: tab.id)
        tab.attach(terminal)
        claudeTabs.append(tab)
        if !inBackground || activeClaudeID == nil { activeClaudeID = tab.id }
        sessionsChanged()
        // A session in another folder of the workspace starts as that folder's own settings say.
        let settings = tab.workspaceFolder.map { ProjectSettings.load(from: $0) } ?? projectSettings()
        let options = Preferences.applyingSessionDefaults(to: options, project: settings)
        tab.choices = SessionChoices(options)
        terminal.start(launch(for: tab, mode: .new(sessionID: sessionID), executable, environment, options))
        if !inBackground { focusSoon(tab) }
        return tab
    }

    /// The command line for a tab's session. Linked folders are added to whatever else was asked for.
    private func launch(
        for tab: SessionTab, mode: ClaudeLaunch.Mode, _ executable: URL, _ environment: ShellEnvironment,
        _ options: ClaudeLaunch.Options = .init()
    ) -> ProcessLaunch {
        var options = options
        let directory = tab.workingDirectory(in: root)
        // The rest of the workspace: for a session in one of its folders that includes the project itself.
        let workspace = (tab.workspaceFolder == nil ? [] : [root]) + app.linkedFolders(of: root)
        options.additionalDirectories += workspace.filter { $0.path != directory.path }
        app.shareWorkspace(of: root, with: &options, workingIn: directory)
        options.disallowedTools += app.mcpServersOff(in: directory).sorted().map(MCPToolName.rule(forServer:))
        return ClaudeLaunch.make(
            executable: executable, mode: mode, projectDirectory: directory, base: environment.variables,
            tabID: tab.id, renderer: renderer, bridge: app.sessionBridge(for: directory),
            idePort: linkEditor(to: tab, in: directory), options: options,
            capabilities: noteVersion(of: executable, for: tab))
    }

    /// Continues a session: one restored from last time, or one whose process has ended.
    func resume(_ tab: SessionTab) {
        guard tab.isClaude, !tab.isRunning else { return }
        guard let environment = app.environment, let executable = claude?.path else {
            launchError = "Claude Code was not found on your PATH."
            return
        }
        launchError = nil
        // The conversation the tab holds now, which is not the one it started with once the user has
        // cleared or resumed inside it. Looked up before the new process resets what the old one reported.
        let mode = resumeMode(for: tab)
        // A fresh terminal: the old screen belongs to a process that is gone.
        let terminal = makeTerminal(id: tab.id)
        tab.attach(terminal)
        activeClaudeID = tab.id
        terminal.start(launch(for: tab, mode: mode, executable, environment, tab.launchOptions))
        focusSoon(tab)
        sessionsChanged()
    }

    // MARK: Shell terminals

    /// A terminal tab with the user's shell, or with `launch` (a program of its own) under `title`.
    func newShell(running launch: ProcessLaunch? = nil, title: String? = nil) {
        panels.terminalVisible = true
        guard let environment = app.environment else { return }
        shellCounter += 1
        let tab = SessionTab(kind: .shell, fallbackTitle: title ?? "Terminal \(shellCounter)")
        let terminal = makeTerminal(id: tab.id)
        tab.attach(terminal)
        shellTabs.append(tab)
        activeShellID = tab.id
        terminal.start(launch ?? ProcessLaunch.shell(projectDirectory: root, base: environment.variables))
        focusSoon(tab)
    }

    func toggleTerminalPanel() {
        panels.terminalVisible.toggle()
        if panels.terminalVisible {
            if shellTabs.isEmpty { newShell() } else if let tab = activeShell { focusSoon(tab) }
        }
    }

    // MARK: Selecting and closing

    func select(_ tab: SessionTab) {
        if tab.isClaude { activeClaudeID = tab.id } else { activeShellID = tab.id }
        if tab.isClaude { sessionsChanged() }
        tab.markRead()
        focusSoon(tab)
    }

    // MARK: Live status

    /// Whether the user can see this session right now: a turn that finishes in view needs no badge.
    private func isVisible(_ tab: SessionTab) -> Bool {
        NSApp.isActive && panels.claudeVisible && activeClaudeID == tab.id && !isCoveredByHistory(tab)
            && (tab.terminal?.isInKeyWindow ?? false || isShownAsConversation(tab) && NSApp.keyWindow != nil)
    }

    /// Delivers a hook event to the tab it belongs to. Returns false when the tab is not in this window.
    func receive(_ event: HookEvent, forTab tabID: UUID) -> Bool {
        guard let tab = claudeTabs.first(where: { $0.id == tabID }) else { return false }
        tab.receive(event, isVisible: isVisible(tab))
        return true
    }

    /// The app came to the front: whatever session is showing has now been seen.
    func markVisibleRead() {
        if let tab = activeClaude, panels.claudeVisible, !isCoveredByHistory(tab) { tab.markRead() }
    }

    /// Passes a tab's status changes on to the app, for the Dock badge and notifications.
    private func watch(_ tab: SessionTab) {
        tab.onStatusChange = { [weak self, weak tab] status in
            guard let self, let tab else { return }
            self.app.sessionStatusChanged(tab, in: self.root, to: status, isVisible: self.isVisible(tab))
        }
        tab.onRecordChange = { [weak self] in self?.sessionsChanged() }
    }

    func focusSoon(_ tab: SessionTab) {
        // The terminal view joins the window on the next layout pass.
        for delay in [0.05, 0.25] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak tab] in tab?.terminal?.focus() }
        }
    }

    /// Closes a tab. A running Claude session is only closed after the user confirms.
    func close(_ tab: SessionTab) {
        if tab.isClaude, tab.isRunning {
            let alert = NSAlert()
            alert.messageText = "End “\(tab.title)”?"
            alert.informativeText =
                "Claude Code will be asked to exit. The conversation stays in its history and can be resumed."
            alert.addButton(withTitle: "End session")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        remove(tab)
        app.refreshDockBadge()
        if let terminal = tab.terminal, terminal.isRunning {
            Task { await terminal.close() }
        }
    }

    /// Takes in a session that is not started yet: a row waiting to be resumed.
    func adopt(_ tab: SessionTab) {
        claudeCounter += 1
        watch(tab)
        claudeTabs.append(tab)
    }

    func remove(_ tab: SessionTab) {
        tab.ide?.shutdown()
        if tab.isClaude {
            guard let index = claudeTabs.firstIndex(where: { $0.id == tab.id }) else { return }
            claudeTabs.remove(at: index)
            if activeClaudeID == tab.id {
                activeClaudeID = claudeTabs.indices.contains(index) ? claudeTabs[index].id : claudeTabs.last?.id
            }
            sessionsChanged()
        } else {
            guard let index = shellTabs.firstIndex(where: { $0.id == tab.id }) else { return }
            shellTabs.remove(at: index)
            if activeShellID == tab.id {
                activeShellID = shellTabs.indices.contains(index) ? shellTabs[index].id : shellTabs.last?.id
            }
            if shellTabs.isEmpty { panels.terminalVisible = false }
        }
    }

    var runningClaudeCount: Int { claudeTabs.filter(\.isRunning).count }

    /// Ends every process at once. Used when the window closes or the app quits.
    func terminateAll() {
        for tab in claudeTabs + shellTabs {
            tab.ide?.shutdown()
            tab.terminal?.terminateNow()
        }
    }

    // MARK: Saved state

    /// What is kept about the sessions between launches, in the order of their rows.
    var ledger: SessionLedger {
        SessionLedger(sessions: claudeTabs.compactMap(\.record), activeTabID: activeClaudeID)
    }

    /// Asks for the ledger to be written. Several changes in one pass of the run loop cost one write.
    func sessionsChanged() {
        guard !isSaveScheduled else { return }
        isSaveScheduled = true
        Task { [weak self] in
            self?.isSaveScheduled = false
            self?.onSessionsChange?()
        }
    }

    /// Brings back last time's sessions as tabs waiting to be resumed, in their order, with the one
    /// that was on screen selected.
    ///
    /// Nothing is thrown away here. Whether Claude Code still has each conversation is looked up
    /// afterwards, off the main thread (`reconcileWithClaudeCode`), and only a tab in which nothing
    /// was ever asked goes then.
    func restore(_ ledger: SessionLedger, panels: WorkspaceState.Panels?) {
        if let panels { self.panels = panels }
        self.panels.terminalVisible = false
        for record in ledger.sessions where !claudeTabs.contains(where: { $0.id == record.tabID }) {
            let tab = SessionTab(
                id: record.tabID, kind: .claude(sessionID: UUID(uuidString: record.sessionID) ?? UUID()),
                fallbackTitle: record.title, lineage: record.lineage)
            tab.restore(from: record)
            watch(tab)
            claudeTabs.append(tab)
        }
        // Continue the numbering after the highest restored "Session N", so two tabs never share a name.
        let numbers = claudeTabs.compactMap { tab -> Int? in
            tab.fallbackTitle.hasPrefix("Session ") ? Int(tab.fallbackTitle.dropFirst("Session ".count)) : nil
        }
        claudeCounter = max(claudeTabs.count, numbers.max() ?? 0)
        activeClaudeID = claudeTabs.first { $0.id == ledger.activeTabID }?.id ?? claudeTabs.first?.id
        reconcileWithClaudeCode()
    }
}

extension SessionsModel {
    /// Starts a new session that begins as a copy of `tab`'s conversation; `tab` carries on unchanged.
    /// The fork is listed under the session it came from and works in the same folder.
    @discardableResult
    func fork(_ tab: SessionTab) -> SessionTab? {
        guard let source = tab.currentSessionID, let environment = app.environment, let executable = claude?.path
        else {
            launchError = "This session has no saved conversation to fork yet."
            return nil
        }
        launchError = nil
        claudeCounter += 1
        let sessionID = UUID()
        var lineage = tab.lineage ?? SessionLineage()
        lineage.parentTabID = tab.id
        lineage.task = nil
        let fork = SessionTab(
            kind: .claude(sessionID: sessionID), fallbackTitle: "Fork of \(tab.title)", lineage: lineage)
        watch(fork)
        let terminal = makeTerminal(id: fork.id)
        fork.attach(terminal)
        claudeTabs.append(fork)
        activeClaudeID = fork.id
        sessionsChanged()
        terminal.start(
            launch(for: fork, mode: .fork(source: source, sessionID: sessionID), executable, environment))
        focusSoon(fork)
        return fork
    }

    /// Opens a conversation from Claude Code's history in a new tab and resumes it, in the workspace
    /// folder it ran in when that is not the project's own.
    func resumeFromHistory(sessionID: String, title: String, folder: URL? = nil) {
        guard let id = UUID(uuidString: sessionID) else {
            launchError = "This session's id is not one Claude Code can resume."
            return
        }
        panels.claudeVisible = true
        if let existing = claudeTabs.first(where: { $0.currentSessionID == id.uuidString.lowercased() }) {
            if existing.isRunning { select(existing) } else { resume(existing) }
            return
        }
        claudeCounter += 1
        let lineage = folder.flatMap { $0.path == root.path ? nil : SessionLineage(folderPath: $0.path) }
        let tab = SessionTab(kind: .claude(sessionID: id), fallbackTitle: title, lineage: lineage)
        tab.noteConversation(at: nil, named: nil)
        watch(tab)
        claudeTabs.append(tab)
        resume(tab)
    }
}
