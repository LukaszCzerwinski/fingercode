import AppKit
import ClaudeBridge
import EditorKit
import FingerCodeCore
import Foundation
import GitKit

/// A task about to be handed to a new session, as the Delegate sheet edits it.
struct DelegationDraft: Identifiable {
    enum Place: Hashable { case projectFolder, newWorktree }

    let id = UUID()
    var task: String
    /// The session the task comes from, which the result can be handed back to.
    var parentTabID: UUID?
    /// The folder of the workspace the task is for; nil is the window's own project.
    var folderPath: String?
    var place = Place.projectFolder
    var branch = ""
    /// False once the user typed a branch name of their own.
    var branchFollowsTask = true
    var model = ""
    var permissionMode: ClaudeLaunch.PermissionMode?
    var effort: ClaudeLaunch.Effort?
    var opensInBackground = false

    var trimmedTask: String { task.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The branch name suggested for the task as it reads now.
    var suggestedBranch: String {
        guard !trimmedTask.isEmpty else { return "" }
        let title = Delegation.title(forTask: task, limit: 48)
        return GitClient.suggestedBranchName(fromTitle: title, maxLength: 40).map { "task/" + $0 } ?? ""
    }
}

/// Why a task could not be delegated, in words for the sheet.
struct DelegationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension ProjectModel {
    /// Opens the Delegate sheet. The active session becomes the parent.
    func beginDelegation(task: String = "") {
        delegation = DelegationDraft(task: task, parentTabID: sessions.activeClaude?.id)
    }

    /// Delegates files: the task starts with them as `@path` mentions.
    func beginDelegation(files: [URL]) {
        let mentions = files.map { ComposerState.reference(to: $0.path, projectRoot: root.path) }.sorted()
        beginDelegation(task: mentions.joined(separator: " ") + (mentions.isEmpty ? "" : "\n\n"))
    }

    /// From the menu: the editor's selection when an editor has the keyboard, otherwise an empty task.
    func beginDelegationFromEditorOrSession() {
        // An editor has the keyboard when its controller is in the responder chain.
        let chain = sequence(first: NSApp.keyWindow?.firstResponder) { $0?.nextResponder }
        if activeDocument != nil, chain.contains(where: { $0 is CodeEditorController }) {
            beginDelegationFromEditor()
        } else {
            beginDelegation()
        }
    }

    /// Delegates the editor's selection, or the file when nothing is selected.
    func beginDelegationFromEditor() {
        guard let document = activeDocument else {
            beginDelegation()
            return
        }
        let mention = ComposerState.reference(to: document.url.path, projectRoot: root.path)
        let text = document.text as NSString
        let selection = document.selection
        guard selection.length > 0, NSMaxRange(selection) <= text.length else {
            beginDelegation(task: mention + "\n\n")
            return
        }
        let first = text.substring(to: selection.location).reduce(1) { $1.isNewline ? $0 + 1 : $0 }
        let selected = text.substring(with: selection)
        let last =
            first + max(0, selected.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count - 1)
        let lines = first == last ? "line \(first)" : "lines \(first)-\(last)"
        beginDelegation(task: "\(mention) (\(lines)):\n```\n\(selected)\n```\n\n")
    }

    /// Creates the work tree if one was asked for, then starts the session with the task as its first prompt.
    func delegate(_ draft: DelegationDraft) async throws {
        var lineage = SessionLineage(parentTabID: draft.parentTabID, task: draft.trimmedTask)
        // In another folder of the workspace the session runs there, and the work tree is of its repository.
        let base = draft.folderPath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? root
        if base.path != root.path { lineage.folderPath = base.path }
        if draft.place == .newWorktree {
            let branch = draft.branch.trimmingCharacters(in: .whitespaces)
            guard GitClient.isValidBranchName(branch) else {
                throw DelegationError(message: "\"\(branch)\" is not a valid branch name.")
            }
            let directory = Delegation.worktreeDirectory(forProject: base, branch: branch)
            guard !FileManager.default.fileExists(atPath: directory.path) else {
                throw DelegationError(message: "\(directory.path) already exists. Choose another branch name.")
            }
            let head = await app.git.head(at: base)
            try FileManager.default.createDirectory(
                at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await app.git.addWorktree(path: directory, branch: branch, createBranch: true, at: base)
            lineage.worktreePath = directory.path
            lineage.branch = branch
            lineage.baseBranch = head.flatMap { $0.isDetached ? nil : $0.name }
        }
        let model = draft.model.trimmingCharacters(in: .whitespaces)
        let options = ClaudeLaunch.Options(
            model: model.isEmpty ? nil : model, permissionMode: draft.permissionMode, effort: draft.effort,
            initialPrompt: draft.trimmedTask)
        let tab = sessions.startClaudeSession(
            title: Delegation.title(forTask: draft.trimmedTask), lineage: lineage, options: options,
            inBackground: draft.opensInBackground)
        if tab == nil, let failure = sessions.launchError { throw DelegationError(message: failure) }
    }

    /// The session that delegated `tab`'s task, while its tab is still open.
    func parent(of tab: SessionTab) -> SessionTab? {
        guard let id = tab.lineage?.parentTabID else { return nil }
        return sessions.claudeTabs.first { $0.id == id }
    }

    /// Puts a delegated session's result into its parent's composer: the final reply, what it changed,
    /// and the branch it worked on.
    func handBackResult(of child: SessionTab) async {
        guard let parent = parent(of: child) else { return }
        let conversation = await Self.conversation(of: child)
        let reply = child.activity.lastReply ?? conversation?.turns.last?.finalReply
        let files = await changedFiles(of: child, conversation: conversation)
        let summary = Delegation.resultSummary(
            childTitle: child.title, task: child.lineage?.task, reply: reply, changedFiles: files,
            branch: child.lineage?.branch, worktreePath: child.lineage?.worktreePath)
        insertIntoComposer(summary, of: parent)
    }

    private static func conversation(of tab: SessionTab) async -> Conversation? {
        guard let path = tab.activity.transcriptPath, let sessionID = tab.currentSessionID else { return nil }
        return await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)).map {
                TranscriptParser.conversation(from: $0, sessionID: sessionID)
            }
        }.value
    }

    /// In a work tree: everything that differs from the base branch, committed or not, as git reports it.
    /// In the project folder, where other sessions work too: the files this session's tools edited.
    private func changedFiles(of tab: SessionTab, conversation: Conversation?) async -> [String] {
        guard let lineage = tab.lineage, let path = lineage.worktreePath, let base = lineage.baseBranch else {
            let edited = conversation?.turns.flatMap(\.editedFiles) ?? []
            return Array(Set(edited)).sorted().map { root.relativePath(to: $0) }
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        var lines: [String] = []
        if let committed = try? await app.git.output(["diff", "--name-status", "\(base)...HEAD", "--"], in: directory) {
            lines += String(decoding: committed, as: UTF8.self).split(separator: "\n").map {
                $0.replacingOccurrences(of: "\t", with: " ")
            }
        }
        if let status = await app.git.status(at: directory) {
            lines += status.entries.map { "\($0.path) (not committed)" }
        }
        return lines
    }
}

extension URL {
    /// `path` relative to this folder when it lies inside it, otherwise unchanged.
    fileprivate func relativePath(to path: String) -> String {
        let prefix = self.path.hasSuffix("/") ? self.path : self.path + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}
