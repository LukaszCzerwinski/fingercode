import ClaudeBridge
import EditorKit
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

    var canMentionSelection: Bool { activeDocument != nil && sessions.activeClaude?.ide?.isConnected == true }

    /// Puts `@file#Lx-y` for the editor's selection into the active session's prompt and moves focus there.
    func mentionSelectionInSession() {
        guard let document = activeDocument, let tab = sessions.activeClaude, let ide = tab.ide else { return }
        let selection = IDESelection(filePath: document.url.path, text: document.text, range: document.selection)
        var lines: ClosedRange<Int>?
        if !selection.text.isEmpty {
            // An end at the start of a line does not take that line in.
            let last = selection.endCharacter == 0 ? max(selection.startLine, selection.endLine - 1) : selection.endLine
            lines = selection.startLine...last
        }
        ide.mention(filePath: document.url.path, lines: lines)
        sessions.panels.claudeVisible = true
        sessions.select(tab)
        sessions.focusSoon(tab)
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
