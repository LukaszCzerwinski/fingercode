import ClaudeBridge
import EditorKit
import FingerCodeCore
import Foundation

extension SessionsModel {
    /// Gives the tab its link to the editor, if the user wants one, and returns the port its session
    /// should connect to. A tab keeps its link across a restart of its process.
    func linkEditor(to tab: SessionTab, in directory: URL) -> UInt16? {
        guard projectSettings().linksSessionsToEditor ?? Preferences.linksSessionsToEditor else {
            tab.ide?.shutdown()
            tab.ide = nil
            return nil
        }
        if let port = tab.ide?.port { return port }
        let ide = SessionIDE(workspace: directory, sessionTitle: tab.title, claudeDirectory: app.claudeDirectory)
        // A change waiting for a decision must be in view, so the editor area comes back if it was hidden.
        ide?.onProposal = { [weak self] in self?.panels.agentFirst = false }
        ide?.currentSelection = { [weak self] in self?.currentSelection() }
        ide?.diagnosticsProvider = { [weak self] in self?.diagnosticsJSON($0) ?? "[]" }
        tab.ide = ide
        return ide?.port
    }

    /// The change waiting longest for the user's decision, with the session that proposed it.
    var pendingProposal: (tab: SessionTab, proposal: SessionIDE.Proposal)? {
        for tab in claudeTabs {
            if let proposal = tab.ide?.proposals.first { return (tab, proposal) }
        }
        return nil
    }

    var proposalCount: Int { claudeTabs.reduce(0) { $0 + ($1.ide?.proposals.count ?? 0) } }

    /// Sessions whose Claude Code is connected to the editor.
    var linkedTabs: [SessionTab] { claudeTabs.filter { $0.ide?.isConnected == true } }
}

extension ProjectModel {
    /// Tells connected sessions which file and lines are selected, once the selection has settled.
    func selectionChanged(in document: EditorDocument) {
        selectionShare?.cancel()
        guard !sessions.linkedTabs.isEmpty else { return }
        selectionShare = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.activeDocument === document else { return }
            let selection = IDESelection(filePath: document.url.path, text: document.text, range: document.selection)
            guard selection != self.sharedSelection else { return }
            self.sharedSelection = selection
            for tab in self.sessions.linkedTabs { tab.ide?.share(selection) }
        }
    }

    /// The active editor's selection, as Claude Code is told it.
    var editorSelection: IDESelection? {
        activeDocument.map { IDESelection(filePath: $0.url.path, text: $0.text, range: $0.selection) }
    }

    /// An editor with a file, and a session to tell about it. The session need not be connected to the
    /// editor: the reference is written into its prompt either way.
    var canMentionSelection: Bool { activeDocument != nil && sessions.activeClaude?.isRunning == true }

    /// Puts a reference to the editor's selection (`@file#L24-26`), or to its file when nothing is selected,
    /// into the active session's prompt, and gives that prompt the keyboard so the rest can be typed.
    ///
    /// A session shown as steps gets it in its prompt field, as a marker where the caret was. One shown as
    /// its terminal gets it in Claude Code's own input line: through the editor connection, the way Claude
    /// Code takes a mention from an editor, or typed there when the session is not connected.
    func mentionSelectionInSession() {
        guard let document = activeDocument, let tab = sessions.activeClaude, tab.isRunning else { return }
        let lines = Self.mentionedLines(in: document)
        // Counted from where the session's mentions count from (see `ComposerView`), lines from 1.
        let reference = ComposerState.reference(
            to: document.url.path, projectRoot: (tab.workspaceFolder ?? root).path,
            lines: lines.map { ($0.lowerBound + 1)...($0.upperBound + 1) })
        if mentionGoesToPromptField(of: tab) {
            showConversationOfActiveSession()
            if isShowingSteps(of: tab) {
                tab.composer.mention(reference)
                tab.composer.requestFocus()
                return
            }
        }
        sessions.panels.claudeVisible = true
        navigator.isShowingHistory = false
        if let ide = tab.ide, ide.isConnected {
            ide.mention(filePath: document.url.path, lines: lines)
        } else {
            tab.terminal?.paste(reference + " ")
        }
        // The terminal takes the keyboard once it is back in the panel.
        sessions.select(tab)
    }

    /// Whether a mention for `tab` goes into its prompt field rather than its terminal: whichever of the two
    /// the panel shows, or will show once it is opened. A session with no conversation yet has only its
    /// terminal.
    private func mentionGoesToPromptField(of tab: SessionTab) -> Bool {
        guard tab.currentSessionID != nil else { return false }
        if isShowingSteps(of: tab) { return true }
        if !navigator.isShowingHistory { return false }
        // The panel holds other history: the session comes back the way sessions are shown.
        let prefersSteps = UserDefaults.standard.object(forKey: AgentViewMode.settingKey) as? Bool
        return prefersSteps ?? AgentViewMode.startsWithSteps
    }

    private func isShowingSteps(of tab: SessionTab) -> Bool {
        guard let sessionID = tab.currentSessionID else { return false }
        return navigator.isShowingHistory && navigator.openSession?.id == sessionID
    }

    /// The selected lines, 0-based and inclusive; nil when nothing is selected. An end at the start of a
    /// line does not take that line in.
    private static func mentionedLines(in document: EditorDocument) -> ClosedRange<Int>? {
        let selection = IDESelection(filePath: document.url.path, text: document.text, range: document.selection)
        guard !selection.text.isEmpty else { return nil }
        let last = selection.endCharacter == 0 ? max(selection.startLine, selection.endLine - 1) : selection.endLine
        return selection.startLine...last
    }
}

extension ProjectModel {
    /// Opens the definition of the symbol at the cursor, when the file's language server knows it.
    func goToDefinition() {
        guard let document = activeDocument else { return }
        guard languages.hasServer(for: document) else {
            report("No language server is running for \(document.name).")
            return
        }
        Task {
            if let found = await languages.definition(at: document.selection, in: document) {
                open(found.url, line: found.line + 1, column: found.character + 1)
            } else {
                report("No definition found for the symbol at the cursor.")
            }
        }
    }

    /// Shows the declaration and documentation of the symbol at the cursor, under the editor.
    func showSymbolInfo() {
        guard let document = activeDocument else { return }
        guard languages.hasServer(for: document) else {
            report("No language server is running for \(document.name).")
            return
        }
        Task {
            let info = await languages.hover(at: document.selection, in: document)
            document.symbolInfo = info ?? "The language server has nothing to say about what is at the cursor."
        }
    }

    /// Asks the language server quietly as the owner types. An answer that is empty, or that arrives
    /// after typing moved on, changes nothing.
    func completeWhileTyping(in document: EditorDocument) {
        guard Preferences.completesWhileTyping, languages.hasServer(for: document) else { return }
        Task {
            let items = await languages.completions(at: document.selection, in: document)
            if !items.isEmpty { document.offer(items, automatic: true) }
        }
    }

    /// Lists what the language server offers at the cursor, in a list there.
    func complete() {
        guard let document = activeDocument else { return }
        guard languages.hasServer(for: document) else {
            report("No language server is running for \(document.name).")
            return
        }
        Task {
            let items = await languages.completions(at: document.selection, in: document)
            if items.isEmpty {
                document.symbolInfo = "The language server offers nothing to complete here."
            } else {
                document.offer(items)
            }
        }
    }
}
