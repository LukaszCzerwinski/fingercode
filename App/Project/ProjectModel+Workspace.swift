import AppKit
import EditorKit
import FileSystemKit
import FingerCodeCore
import GitKit
import Observation
import SearchKit
import SwiftUI

// MARK: - Workspace state

extension ProjectModel {
    private var workspaceState: WorkspaceState {
        var state = WorkspaceState(
            groups: groups.map { group in
                WorkspaceState.Group(
                    tabs: group.tabs.filter { !$0.isPreview }.map { tree.relativePath(of: $0.document.url) },
                    selected: group.selected.map { tree.relativePath(of: $0.url) })
            },
            activeGroup: groups.firstIndex { $0.id == activeGroupID } ?? 0,
            splitsStacked: splitAxis == .vertical,
            expandedFolders: tree.expandedRelativePaths,
            showIgnored: tree.showIgnored,
            recentFiles: recentFiles)
        state.rootFolded = tree.isFolded ? true : nil
        state.panels = sessions.panels
        return state
    }

    /// Reopens the tabs, splits and expanded folders from last time. Files that no longer exist are skipped.
    func restoreWorkspace() {
        let state = stateStore.load(for: root)
        restoreSessions(legacy: state?.sessions, panels: state?.panels)
        guard let state else { return }
        savedState = state
        tree.isFolded = state.rootFolded ?? false
        tree.showIgnored = state.showIgnored
        tree.restoreExpanded(state.expandedFolders)
        recentFiles = state.recentFiles
        splitAxis = state.splitsStacked ? .vertical : .horizontal
        var documents: [String: EditorDocument] = [:]
        var restored: [EditorGroup] = []
        for saved in state.groups {
            let group = EditorGroup()
            for path in saved.tabs {
                // A file of another folder of the workspace is saved by its whole path.
                let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
                var isDirectory: ObjCBool = false
                guard !path.isEmpty, FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                    !isDirectory.boolValue
                else { continue }
                let document = documents[path] ?? makeDocument(url, shownNow: false)
                documents[path] = document
                group.tabs.append(EditorTab(document: document, isPreview: false))
            }
            group.selectedID = saved.selected.flatMap { documents[$0]?.id } ?? group.tabs.first?.id
            if !group.tabs.isEmpty { restored.append(group) }
        }
        if !restored.isEmpty {
            groups = restored
            activeGroupID = restored[min(state.activeGroup, restored.count - 1)].id
        }
    }

    /// Brings back the sessions from their ledger. A project last opened by a build that kept them
    /// with the window's layout has them read from there, once.
    private func restoreSessions(legacy: [WorkspaceState.Session]?, panels: WorkspaceState.Panels?) {
        let ledger = ledgerStore.load(for: root) ?? SessionLedger(legacy: legacy ?? [])
        sessions.restore(ledger, panels: panels)
        // Written at once when something about a session changes, not at the next autosave: a session
        // started a second before a crash is still there afterwards.
        sessions.onSessionsChange = { [weak self] in self?.persistSessions() }
    }

    /// Writes the sessions' ledger if it changed since the last write.
    func persistSessions() {
        let ledger = sessions.ledger
        guard ledger != savedLedger else { return }
        do {
            try ledgerStore.save(ledger, for: root)
            savedLedger = ledger
        } catch {
            Log.app.error("Could not save the sessions: \(error.localizedDescription)")
        }
    }

    /// Writes the workspace state if it changed since the last write.
    func persistWorkspace() {
        persistSessions()
        let state = workspaceState
        guard state != savedState else { return }
        do {
            try stateStore.save(state, for: root)
            savedState = state
        } catch {
            Log.app.error("Could not save workspace state: \(error.localizedDescription)")
        }
    }
}

extension ProjectModel {
    /// Claude Code's data folder when it is not `~/.claude`: `CLAUDE_CONFIG_DIR` from the user's shell.
    var claudeDirectory: URL? {
        guard let path = app.environment?.variables["CLAUDE_CONFIG_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }
}

extension ProjectModel {
    /// Shows the active Claude session as a conversation that follows the session as it runs.
    func showConversationOfActiveSession() {
        guard let tab = sessions.activeClaude, let sessionID = tab.currentSessionID else { return }
        sessions.panels.claudeVisible = true
        navigator.useClaudeDirectory(claudeDirectory)
        guard let file = tab.transcriptFile(in: navigator.store, project: root) else { return }
        navigator.open(sessionID: sessionID, file: file, title: tab.title)
        navigator.isShowingHistory = true
    }
}

extension ProjectModel {
    /// Puts the active session on screen: as steps when that is how sessions are shown and it has a
    /// process to follow, as its terminal otherwise.
    func showActiveSession(asSteps: Bool) {
        if asSteps, sessions.activeClaude?.isRunning == true {
            showConversationOfActiveSession()
        } else {
            navigator.isShowingHistory = false
            navigator.close()
        }
    }
}

extension ProjectModel {
    /// Tells the sessions model what the Navigator is covering, so "seen" is judged by what is on screen.
    func connectSessionsToNavigator() {
        sessions.projectSettings = { [weak self] in self?.settings ?? ProjectSettings() }
        sessions.openFile = { [weak self] in self?.open($0, line: $1, column: $2) }
        // The history lists the sessions of every folder of the workspace.
        navigator.workspaceFolders = { [weak self] in
            guard let self else { return [] }
            return app.linkedFolders(of: root)
        }
        // History covers a session unless what it shows is that session's own conversation.
        sessions.isCoveredByHistory = { [navigator] tab in
            navigator.isShowingHistory && navigator.openSession?.id != tab.currentSessionID
        }
        sessions.currentSelection = { [weak self] in self?.editorSelection }
        sessions.diagnosticsJSON = { [weak self] in self?.languages.protocolJSON(for: $0) ?? "[]" }
        sessions.isShownAsConversation = { [navigator] tab in
            navigator.isShowingHistory && navigator.openSession?.id == tab.currentSessionID
        }
        // A diff, a conflict or a review opened from Changes is shown where the editor is.
        changes.onShow = { [weak self] in self?.revealEditor() }
    }
}

extension ProjectModel {
    /// Raises this project's window.
    func bringWindowToFront() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let title = root.lastPathComponent
        NSApp.windows.first { $0.title == title && $0.isVisible }?.makeKeyAndOrderFront(nil)
    }
}

extension SessionsModel {
    /// The running session tab a conversation belongs to, if there is one.
    func liveTab(forSession sessionID: String) -> SessionTab? {
        claudeTabs.first { $0.isRunning && $0.currentSessionID == sessionID }
    }
}

extension ProjectModel {
    /// Keeps a tab that was only a preview.
    func pin(_ document: EditorDocument) {
        for group in groups {
            if let slot = group.tabs.firstIndex(where: { $0.id == document.id }) { group.tabs[slot].isPreview = false }
        }
    }
}

extension ProjectModel {
    /// Brings the editor back beside the agents panel when it was put away: something was opened in it.
    func revealEditor() {
        if sessions.panels.agentFirst { sessions.panels.agentFirst = false }
    }

    /// Gives the keyboard to the session on screen: its prompt field when it is shown as steps, its
    /// terminal otherwise. For when the editor goes out of view and must not keep taking the typing.
    func focusActiveSession() {
        guard let tab = sessions.activeClaude else {
            window?.makeFirstResponder(nil)
            return
        }
        if navigator.isShowingHistory, navigator.openSession?.id == tab.currentSessionID, tab.isRunning {
            tab.composer.requestFocus()
        } else if navigator.isShowingHistory {
            window?.makeFirstResponder(nil)
        } else {
            tab.terminal?.focus()
        }
    }
}

extension ProjectModel {
    /// Shows the active session as a conversation and puts the cursor in its composer.
    func focusComposer() {
        guard let tab = sessions.activeClaude, tab.isRunning else { return }
        showConversationOfActiveSession()
        tab.composer.requestFocus()
    }
}

extension ProjectModel {
    /// Switches the active session between its terminal and its conversation.
    func toggleConversationOfActiveSession() {
        guard let tab = sessions.activeClaude else { return }
        // The choice is kept: the next session picked is shown the same way.
        let showsSteps = !(navigator.isShowingHistory && navigator.openSession?.id == tab.currentSessionID)
        UserDefaults.standard.set(showsSteps, forKey: AgentViewMode.settingKey)
        if showsSteps {
            showConversationOfActiveSession()
        } else {
            navigator.isShowingHistory = false
            sessions.select(tab)
        }
    }

    /// Shows the history list, whose field searches every session of the project.
    func searchAllSessions() {
        sessions.panels.claudeVisible = true
        navigator.close()
        navigator.isShowingHistory = true
    }
}

extension ProjectModel {
    /// Gives a document the committed text of its file and its blame, so the editor can mark the lines
    /// that changed and the status bar can say who last changed the line under the cursor.
    func loadCommittedText(for document: EditorDocument) async {
        guard document.content == .text, gitStatus != nil else {
            document.committedText = nil
            document.blame = []
            return
        }
        document.committedText = await app.git.committedText(of: document.url)
        // Blame only what is in a commit; an untracked file has nobody to name.
        let folder = document.url.deletingLastPathComponent()
        let blame = document.committedText == nil ? nil : try? await app.git.blame(path: document.name, at: folder)
        document.blame = blame ?? []
    }
}

extension ProjectModel {
    /// Explorer and git actions report their errors in one place.
    func perform(_ action: () throws -> Void) {
        do { try action() } catch { report(error.localizedDescription) }
    }

    /// Tells the user something asked for could not be done; nil takes the message away.
    func report(_ message: String?) { operationError = message }

    func dismissOperationError() { report(nil) }

    /// Writes what the project sets to its settings file, unless the file already says the same.
    func saveSettings() {
        guard settings != ProjectSettings.load(from: root) else { return }
        perform { try settings.save(to: root) }
    }
}
