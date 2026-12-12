import DesignSystem
import GitKit
import SwiftUI

/// One work tree of the project's repository, with what is needed to decide what to do with it.
struct WorktreeEntry: Identifiable {
    let worktree: GitWorktree
    /// Files with uncommitted changes, or nil when the status could not be read.
    var changeCount: Int?
    /// Commits on its branch and on the base branch that the other does not have.
    var distance: GitAheadBehind?
    var id: URL { worktree.path }

    var name: String { worktree.branch ?? String(worktree.head.prefix(7)) }

    var state: String {
        var parts: [String] = []
        if worktree.isPrunable { parts.append("folder is gone") }
        if let changeCount { parts.append(changeCount == 0 ? "clean" : "\(changeCount) uncommitted") }
        if let distance {
            if distance.ahead > 0 { parts.append("\(distance.ahead) ahead") }
            if distance.behind > 0 { parts.append("\(distance.behind) behind") }
        }
        return parts.joined(separator: " · ")
    }
}

/// The repository's work trees and the actions on them.
@MainActor
@Observable
final class WorktreesModel {
    private(set) var entries: [WorktreeEntry] = []
    private(set) var baseBranch: String?
    /// Local branches that are not checked out anywhere, most recently committed first.
    private(set) var otherBranches: [String] = []
    private(set) var isBusy = false
    var message: String?
    var messageIsError = false

    func load(_ project: ProjectModel) async {
        let git = project.app.git
        do {
            let worktrees = try await git.worktrees(at: project.root)
            let base = worktrees.first { $0.isMain }?.branch
            var loaded: [WorktreeEntry] = []
            for worktree in worktrees where !worktree.isBare {
                var entry = WorktreeEntry(worktree: worktree)
                if !worktree.isPrunable { entry.changeCount = await git.status(at: worktree.path)?.entries.count }
                if !worktree.isMain, let branch = worktree.branch, let base {
                    entry.distance = try? await git.aheadBehind(of: branch, relativeTo: base, at: project.root)
                }
                loaded.append(entry)
            }
            entries = loaded
            baseBranch = base
            let branches = (try? await git.branches(includeRemotes: false, at: project.root)) ?? []
            otherBranches =
                branches.filter { !$0.isHead && $0.worktreePath == nil }
                .sorted { $0.committerDate > $1.committerDate }
                .map(\.name)
        } catch {
            report(error.localizedDescription, isError: true)
        }
    }

    /// Merges the work tree's branch into the branch the main work tree is on.
    func merge(_ entry: WorktreeEntry, in project: ProjectModel) async {
        guard let branch = entry.worktree.branch, let base = baseBranch else { return }
        await run(project) { git in
            switch try await git.merge(branch, at: project.root) {
            case .completed: return "Merged \(branch) into \(base)."
            case .stopped(_, let message):
                throw WorktreeFailure(
                    message: "The merge stopped on conflicts in \(project.root.lastPathComponent). "
                        + "Resolve them there, or run git merge --abort.\n\(message)")
            }
        }
    }

    /// Deletes the work tree's folder. Git refuses when it holds uncommitted work; the branch is kept.
    func remove(_ entry: WorktreeEntry, in project: ProjectModel) async {
        await run(project) { git in
            if entry.worktree.isPrunable {
                try await git.pruneWorktrees(at: project.root)
            } else {
                try await git.removeWorktree(path: entry.worktree.path, at: project.root)
            }
            return "Removed the work tree. The branch \(entry.name) is kept."
        }
    }

    // MARK: Branches and sync

    func fetch(in project: ProjectModel) async {
        await run(project) { git in
            let summary = try await git.fetch(all: true, prune: true, at: project.root)
            return summary.isEmpty ? "Fetched. Nothing new." : summary
        }
    }

    func pull(in project: ProjectModel) async {
        await run(project) { git in
            switch try await git.pull(at: project.root) {
            case .completed: return "Pulled."
            case .stopped(_, let message):
                throw WorktreeFailure(message: "The pull stopped on conflicts. Resolve them, or abort.\n\(message)")
            }
        }
    }

    /// Pushes the current branch. A branch without an upstream is pushed to the first remote and tracks it.
    func push(in project: ProjectModel) async {
        await run(project) { git in
            let status = await git.status(at: project.root)
            if status?.upstream == nil, let branch = status?.branch {
                guard let remote = try await git.remotes(at: project.root).first?.name else {
                    throw WorktreeFailure(message: "This repository has no remote to push to.")
                }
                let summary = try await git.push(remote: remote, branch: branch, setUpstream: true, at: project.root)
                return summary.isEmpty ? "Pushed \(branch) to \(remote)." : summary
            }
            let summary = try await git.push(at: project.root)
            return summary.isEmpty ? "Pushed." : summary
        }
    }

    func switchTo(_ branch: String, create: Bool, in project: ProjectModel) async {
        await run(project) { git in
            try await git.switchBranch(branch, create: create, at: project.root)
            return create ? "Created \(branch) and switched to it." : "Switched to \(branch)."
        }
    }

    func run(_ project: ProjectModel, _ action: (GitClient) async throws -> String) async {
        isBusy = true
        defer { isBusy = false }
        do {
            report(try await action(project.app.git), isError: false)
        } catch {
            report(error.localizedDescription, isError: true)
        }
        await load(project)
        await project.refreshGit()
    }

    private func report(_ text: String, isError: Bool) {
        message = text
        messageIsError = isError
    }
}

struct WorktreeFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The status bar's branch item; opens the list of work trees.
struct BranchStatusItem: View {
    @Environment(ProjectModel.self) private var project
    @State private var isShowingWorktrees = false

    var body: some View {
        if let status = project.gitStatus {
            Button {
                isShowingWorktrees.toggle()
            } label: {
                HStack(spacing: Space.s) {
                    Label(
                        status.branch ?? status.commit.map { String($0.prefix(7)) } ?? "no commits yet",
                        systemImage: status.branch == nil ? "circle.dotted" : "arrow.triangle.branch")
                    if status.ahead > 0 { Text("↑\(status.ahead)").accessibilityLabel("\(status.ahead) ahead") }
                    if status.behind > 0 { Text("↓\(status.behind)").accessibilityLabel("\(status.behind) behind") }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Branch and work trees")
            .accessibilityLabel("Branch \(status.branch ?? "detached"), work trees")
            .popover(isPresented: $isShowingWorktrees, arrowEdge: .top) { WorktreesPopover() }
        } else {
            Text("Not a git repository")
        }
    }
}

private struct WorktreesPopover: View {
    @Environment(ProjectModel.self) private var project
    @Environment(\.openWindow) private var openWindow
    @State private var model = WorktreesModel()
    @State private var pendingRemoval: WorktreeEntry?
    @State private var pendingPullRequest: WorktreeEntry?
    @State private var newBranch = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Branch and work trees").font(.fcHeading).foregroundStyle(Palette.ink)
                Spacer()
                if model.isBusy { ProgressView().controlSize(.small) }
            }
            .padding(Space.m)
            Rectangle().fill(Palette.line).frame(height: 1)
            branchBar
            Rectangle().fill(Palette.line).frame(height: 1)
            ForEach(model.entries) { entry in
                row(entry)
                Rectangle().fill(Palette.line.opacity(0.6)).frame(height: 1)
            }
            if model.entries.count <= 1 {
                Text("Only the project folder itself. Delegate a task into a new work tree to add one (⇧⌘D).")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(Space.m)
            }
            if let message = model.message {
                Text(message)
                    .font(.fcCaption)
                    .foregroundStyle(model.messageIsError ? Palette.error : Palette.inkSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Space.m)
            }
        }
        .frame(width: 460)
        .background(Palette.surface)
        .task { await model.load(project) }
        .confirmationDialog(
            "Remove the work tree \(pendingRemoval?.name ?? "")?",
            isPresented: .init(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval
        ) { entry in
            Button("Remove Work Tree", role: .destructive) { Task { await model.remove(entry, in: project) } }
        } message: { entry in
            Text("\(entry.worktree.path.path) is deleted. Its branch and commits stay in the repository.")
        }
        .confirmationDialog(
            "Push \(pendingPullRequest?.name ?? "") and open a pull request?",
            isPresented: .init(get: { pendingPullRequest != nil }, set: { if !$0 { pendingPullRequest = nil } }),
            presenting: pendingPullRequest
        ) { entry in
            Button("Push and Open in Browser") { Task { await model.openPullRequest(for: entry, in: project) } }
        } message: { _ in
            Text("The branch is pushed to the remote. The pull request itself is created by you, in the browser.")
        }
    }

    /// Sync and branch switching for the project folder.
    private var branchBar: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Button("Fetch") { Task { await model.fetch(in: project) } }
                Button("Pull") { Task { await model.pull(in: project) } }
                    .disabled(project.gitStatus?.upstream == nil)
                    .help(project.gitStatus?.upstream == nil ? "This branch tracks no remote branch yet" : "git pull")
                Button("Push") { Task { await model.push(in: project) } }
                    .help("git push; a new branch is pushed to the first remote and tracks it")
                Spacer()
                Menu("Switch Branch") {
                    ForEach(model.otherBranches, id: \.self) { branch in
                        Button(branch) { Task { await model.switchTo(branch, create: false, in: project) } }
                    }
                    if model.otherBranches.isEmpty { Text("No other local branch") }
                }
                .fixedSize()
            }
            HStack(spacing: Space.s) {
                TextField("New branch", text: $newBranch, prompt: Text("new-branch-name"))
                    .textFieldStyle(.roundedBorder)
                    .font(.fcCode)
                    .onSubmit(createBranch)
                Button("Create and Switch", action: createBranch)
                    .disabled(!GitClient.isValidBranchName(newBranch.trimmingCharacters(in: .whitespaces)))
            }
        }
        .buttonStyle(QuietButtonStyle())
        .disabled(model.isBusy)
        .padding(Space.m)
    }

    private func createBranch() {
        let name = newBranch.trimmingCharacters(in: .whitespaces)
        guard GitClient.isValidBranchName(name) else { return }
        newBranch = ""
        Task { await model.switchTo(name, create: true, in: project) }
    }

    /// The agents that work in this folder.
    private func agents(in entry: WorktreeEntry) -> [SessionTab] {
        let path = entry.worktree.path.resolvingSymlinksInPath().path
        return project.sessions.claudeTabs.filter {
            $0.workingDirectory(in: project.root).resolvingSymlinksInPath().path == path
        }
    }

    private func row(_ entry: WorktreeEntry) -> some View {
        let agents = agents(in: entry)
        let isDirty = (entry.changeCount ?? 0) > 0
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.s) {
                Image(systemName: entry.worktree.isMain ? "folder" : "arrow.triangle.branch")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.inkSecondary)
                Text(entry.name).font(.fcCode).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                if entry.worktree.isMain {
                    Text("project folder").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                }
                Spacer()
                Text(entry.state)
                    .font(.fcCaption)
                    .foregroundStyle(isDirty ? Palette.needsInput : Palette.inkSecondary)
            }
            if !agents.isEmpty, !entry.worktree.isMain {
                Text("Agent: " + agents.map(\.title).joined(separator: ", "))
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .lineLimit(1)
            }
            if !entry.worktree.isMain { actions(entry, agents: agents, isDirty: isDirty) }
        }
        .padding(Space.m)
    }

    private func actions(_ entry: WorktreeEntry, agents: [SessionTab], isDirty: Bool) -> some View {
        HStack(spacing: Space.s) {
            Button("Open in New Window") {
                openWindow(id: WindowID.project, value: entry.worktree.path.asProjectURL.path)
            }
            .disabled(entry.worktree.isPrunable)
            Button("Diff") {
                guard let branch = entry.worktree.branch, let base = model.baseBranch else { return }
                Task { await project.changes.showBranch(branch, against: base, in: project) }
            }
            .disabled(entry.worktree.branch == nil || model.baseBranch == nil)
            .help("What this branch adds since it left \(model.baseBranch ?? "its base"), in the editor area")
            Button("Merge into \(model.baseBranch ?? "base")") {
                Task { await model.merge(entry, in: project) }
            }
            .disabled(
                entry.worktree.branch == nil || model.baseBranch == nil || (entry.distance?.ahead ?? 0) == 0
            )
            .help(
                (entry.distance?.ahead ?? 0) == 0
                    ? "Nothing to merge: the branch has no commits of its own"
                    : "git merge in the project folder")
            Button("Rebase onto \(model.baseBranch ?? "base")") {
                Task { await model.rebase(entry, in: project) }
            }
            .disabled(model.rebaseObstacle(for: entry) != nil)
            .help(model.rebaseObstacle(for: entry) ?? "git rebase in the work tree's folder")
            Button("Pull Request…") { pendingPullRequest = entry }
                .disabled(entry.worktree.branch == nil || (entry.distance?.ahead ?? 0) == 0)
                .help("Push the branch and open GitHub's new pull request page in the browser (needs gh)")
            Spacer()
            Button("Remove…") { pendingRemoval = entry }
                .disabled(isDirty || agents.contains { $0.isRunning })
                .help(
                    isDirty
                        ? "It has uncommitted changes. Commit or discard them first."
                        : agents.contains { $0.isRunning }
                            ? "An agent is working in it. Close that session first."
                            : "Delete the folder; the branch is kept")
        }
        .buttonStyle(QuietButtonStyle())
        .disabled(model.isBusy)
        .padding(.top, 2)
    }
}
