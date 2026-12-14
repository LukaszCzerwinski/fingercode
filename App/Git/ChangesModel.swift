import Foundation
import GitKit
import Observation

/// The project's uncommitted work: what is staged, what is not, the commit being written, and the diff
/// of the file being looked at.
@MainActor
@Observable
final class ChangesModel {
    /// A file whose diff is open in the editor area.
    struct Shown: Equatable {
        var path: String
        var isStaged: Bool
        var file: GitDiff.FileDiff?
        /// Untracked files have no diff in git; their content is shown as added and has no hunk actions.
        var isUntracked = false
        var note: String?
    }

    /// Several files' changes shown read-only: what a step of a session edited, one edit of it, or what
    /// a branch adds.
    struct Review: Equatable {
        var title: String
        var detail: String
        var files: [GitDiff.FileDiff]
        /// The folder the files' relative paths count from; nil for the repository Changes shows.
        var root: String?
        /// The tool call whose edit this is, when it is one.
        var callID: String?
    }

    private(set) var review: Review?
    var message = ""
    var amends = false
    private(set) var isBusy = false
    var failure: String?
    private(set) var shown: Shown?
    /// A conflicted file open in the three-column conflict view.
    private(set) var conflictPath: String?
    /// Whether the log of git commands is open in the editor area.
    private(set) var showsGitOutput = false
    /// Lines of an untracked file shown at most; the rest is counted.
    nonisolated static let untrackedLineLimit = 2000
    /// Called whenever something is opened in the editor area, which brings the editor back into view
    /// if it was put away beside the agents.
    @ObservationIgnored var onShow: (() -> Void)?

    static func staged(in status: GitStatus?) -> [GitStatus.Entry] {
        (status?.entries ?? []).filter(\.isStaged)
    }

    /// Everything not yet in the index: modified, deleted, untracked and conflicted files.
    static func unstaged(in status: GitStatus?) -> [GitStatus.Entry] {
        (status?.entries ?? []).filter { $0.isUnstaged || $0.kind == .untracked || $0.kind == .unmerged }
    }

    func canCommit(_ status: GitStatus?) -> Bool {
        let hasMessage = !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasMessage && !isBusy && (amends || !Self.staged(in: status).isEmpty)
    }

    // MARK: The open diff

    func show(_ entry: GitStatus.Entry, staged: Bool, in project: ProjectModel) async {
        review = nil
        conflictPath = nil
        showsGitOutput = false
        shown = Shown(path: entry.path, isStaged: staged, isUntracked: entry.kind == .untracked)
        onShow?()
        await reloadShown(in: project)
    }

    func closeDiff() {
        shown = nil
        review = nil
        conflictPath = nil
        showsGitOutput = false
    }

    func showGitOutput() {
        closeDiff()
        showsGitOutput = true
        onShow?()
    }

    func showConflict(_ path: String) {
        closeDiff()
        conflictPath = path
        onShow?()
    }

    func show(_ review: Review) {
        shown = nil
        conflictPath = nil
        showsGitOutput = false
        self.review = review
        onShow?()
    }

    /// What `branch` adds since it left `base`, as one read-only review.
    func showBranch(_ branch: String, against base: String, in project: ProjectModel) async {
        do {
            let diff = try await project.app.git.diff(.sinceMergeBase(from: base, to: branch), at: project.changesRoot)
            show(Review(title: branch, detail: "compared with \(base)", files: diff.files))
        } catch {
            failure = error.localizedDescription
        }
    }

    /// Reads the open diff again; closes it when the file no longer differs.
    func reloadShown(in project: ProjectModel) async {
        guard var current = shown else { return }
        let git = project.app.git
        if current.isUntracked {
            current.file = await Self.untrackedDiff(of: current.path, in: project.changesRoot)
            current.note = current.file == nil ? "This file is not text, or could not be read." : nil
        } else {
            let scope: GitDiffScope = current.isStaged ? .index : .workTree
            let diff = try? await git.diff(scope, paths: [current.path], at: project.changesRoot)
            current.file = diff?.files.first
            if let file = current.file {
                current.note = file.isBinary ? "Binary file: there are no lines to show." : nil
            }
        }
        guard shown?.path == current.path, shown?.isStaged == current.isStaged else { return }
        if current.file == nil, !current.isUntracked || current.note == nil {
            // Staged, committed or discarded in the meantime.
            let stillListed = project.changesStatus?.entries.contains { $0.path == current.path } ?? false
            shown = stillListed && current.isUntracked ? current : nil
        } else {
            shown = current
        }
    }

    private static func untrackedDiff(of path: String, in root: URL) async -> GitDiff.FileDiff? {
        let url = root.appendingPathComponent(path)
        return await Task.detached(priority: .userInitiated) { () -> GitDiff.FileDiff? in
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.contains(0),
                let text = String(data: data, encoding: .utf8)
            else { return nil }
            var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if lines.last == "" { lines.removeLast() }
            let hunk = GitDiff.Hunk(
                oldStart: 0, oldCount: 0, newStart: 1, newCount: lines.count,
                header: "@@ -0,0 +1,\(lines.count) @@ new file",
                lines: lines.prefix(untrackedLineLimit).map { GitDiff.Line(kind: .added, text: $0) })
            return GitDiff.FileDiff(oldPath: nil, newPath: path, status: .added, hunks: [hunk])
        }.value
    }

    // MARK: Actions

    func stage(_ paths: [String], in project: ProjectModel) async {
        await run(project) { try await $0.stage(paths: paths, at: project.changesRoot) }
    }

    func unstage(_ paths: [String], in project: ProjectModel) async {
        await run(project) { try await $0.unstage(paths: paths, at: project.changesRoot) }
    }

    func stageAll(in project: ProjectModel) async {
        await run(project) { try await $0.stageAll(at: project.changesRoot) }
    }

    func unstageAll(in project: ProjectModel) async {
        await run(project) { try await $0.unstageAll(at: project.changesRoot) }
    }

    /// Throws away a file's unstaged changes; an untracked file is deleted. Cannot be undone.
    func discard(_ entry: GitStatus.Entry, in project: ProjectModel) async {
        await run(project) {
            try await $0.discardChanges(
                paths: [entry.path], deleteUntracked: entry.kind == .untracked, at: project.changesRoot)
        }
    }

    enum HunkAction { case stage, unstage, discard }

    /// Stages, unstages or discards a hunk, or only the chosen `lines` of it (indices into its lines).
    func apply(
        _ action: HunkAction, to hunk: GitDiff.Hunk, lines: IndexSet? = nil, in project: ProjectModel
    ) async {
        guard let file = shown?.file else { return }
        await run(project) { git in
            switch action {
            case .stage: try await git.stageHunk(hunk, of: file, lines: lines, at: project.changesRoot)
            case .unstage: try await git.unstageHunk(hunk, of: file, lines: lines, at: project.changesRoot)
            case .discard: try await git.discardHunk(hunk, of: file, lines: lines, at: project.changesRoot)
            }
        }
    }

    func commit(in project: ProjectModel) async {
        let text = message
        let amend = amends
        await run(project) { try await $0.commit(message: text, amend: amend, at: project.changesRoot) }
        if failure == nil {
            message = ""
            amends = false
        }
    }

    /// Turning "amend" on with an empty message brings back the last commit's message.
    func amendChanged(in project: ProjectModel) async {
        guard amends, message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let last = try? await project.app.git.lastCommitMessage(at: project.changesRoot) {
            message = last.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func run(_ project: ProjectModel, _ action: (GitClient) async throws -> Void) async {
        isBusy = true
        failure = nil
        do { try await action(project.app.git) } catch { failure = error.localizedDescription }
        await project.refreshChangesRepository()
        await reloadShown(in: project)
        isBusy = false
    }
}
