import DesignSystem
import GitKit
import SwiftUI

extension ChangesModel {
    /// Replaces a conflicted file with one side's version and marks it resolved.
    func resolve(_ path: String, taking side: GitConflictSide, in project: ProjectModel) async {
        await run(project) { git in
            try await git.checkoutConflictSide(side, paths: [path], at: project.changesRoot)
            try await git.markResolved(paths: [path], at: project.changesRoot)
        }
    }

    /// Marks a file resolved as it is now, after its conflict markers were edited away by hand or by a session.
    func markResolved(_ path: String, in project: ProjectModel) async {
        await run(project) { try await $0.markResolved(paths: [path], at: project.changesRoot) }
    }

    /// Puts every change aside, untracked files included, leaving a clean work tree.
    func stashEverything(in project: ProjectModel) async {
        let note = message.trimmingCharacters(in: .whitespacesAndNewlines)
        await run(project) { git in
            let stashed = try await git.stashPush(
                message: note.isEmpty ? nil : note, includeUntracked: true, at: project.changesRoot)
            if !stashed { throw StashFailure(message: "There is nothing to stash.") }
        }
    }

    func applyStash(_ stash: GitStash, removing: Bool, in project: ProjectModel) async {
        await run(project) { git in
            if removing {
                try await git.stashPop(stash.index, at: project.changesRoot)
            } else {
                try await git.stashApply(stash.index, at: project.changesRoot)
            }
        }
    }

    func dropStash(_ stash: GitStash, in project: ProjectModel) async {
        await run(project) { try await $0.stashDrop(stash.index, at: project.changesRoot) }
    }

    func showStash(_ stash: GitStash, in project: ProjectModel) async {
        do {
            let diff = try await project.app.git.stashDiff(stash.index, at: project.changesRoot)
            show(Review(title: stash.message, detail: "\(stash.name) · set aside, not applied", files: diff.files))
        } catch {
            failure = error.localizedDescription
        }
    }
}

private struct StashFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Files git could not merge. Each can be opened to edit, taken whole from one side, or marked resolved.
struct ConflictsSection: View {
    @Environment(ProjectModel.self) private var project
    let entries: [GitStatus.Entry]

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("CONFLICTS  \(entries.count)")
                    .font(.code(size: 10))
                    .tracking(1)
                    .foregroundStyle(Palette.error)
                Text("Resolve a file conflict by conflict, open it to edit, or take one side whole.")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Space.xs)
            .padding(.top, Space.s)
            // Ids of their own: the same path may just have been a row of the lists below, and a lazy stack
            // would keep showing that row.
            ForEach(entries.map { ConflictID(path: $0.path) }) { conflict in
                row(conflict.path)
            }
        }
    }

    private struct ConflictID: Identifiable {
        let path: String
        var id: String { "conflict:" + path }
    }

    private func row(_ path: String) -> some View {
        let changes = project.changes
        return VStack(alignment: .leading, spacing: 3) {
            Button {
                project.open(project.changesRoot.appendingPathComponent(path))
            } label: {
                HStack(spacing: 6) {
                    Text("!").font(.code(size: 11).weight(.bold)).foregroundStyle(Palette.error).frame(width: 12)
                    Text((path as NSString).lastPathComponent).font(.fcBody).foregroundStyle(Palette.ink)
                    Text((path as NSString).deletingLastPathComponent)
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkTertiary)
                        .truncationMode(.head)
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open conflicted file \(path)")
            HStack(spacing: Space.xs) {
                Button("Resolve…") { changes.showConflict(path) }
                    .help("Decide each conflict side by side: mine, the result, theirs")
                    .accessibilityLabel("Resolve conflicts in \(path)")
                Button("Mine") { Task { await changes.resolve(path, taking: .ours, in: project) } }
                    .help(
                        "Keep the current branch's version of the whole file (during a rebase: the branch rebased onto)"
                    )
                    .accessibilityLabel("Keep mine for \(path)")
                Button("Theirs") { Task { await changes.resolve(path, taking: .theirs, in: project) } }
                    .help(
                        "Take the incoming version of the whole file (during a rebase: your own commit being replayed)"
                    )
                    .accessibilityLabel("Take theirs for \(path)")
                Button("Resolved") { Task { await changes.markResolved(path, in: project) } }
                    .help("The file is right as it is now: stage it")
                    .accessibilityLabel("Mark \(path) resolved")
            }
            .buttonStyle(QuietButtonStyle())
            .font(.fcCaption)
            .fixedSize()
        }
        .padding(.horizontal, Space.xs)
        .padding(.vertical, 3)
    }
}

/// Changes set aside with `git stash`, under the changes. A stash opens as a review of what it holds.
struct StashSection: View {
    @Environment(ProjectModel.self) private var project
    @State private var stashes: [GitStash] = []
    @State private var pendingDrop: GitStash?

    var body: some View {
        let hasChanges = !(project.changesStatus?.entries.filter { $0.kind != .ignored }.isEmpty ?? true)
        HStack {
            Text(stashes.isEmpty ? "STASH" : "STASH  \(stashes.count)")
                .font(.code(size: 10))
                .tracking(1)
                .foregroundStyle(Palette.inkTertiary)
            Spacer()
            Button("Stash All") { Task { await project.changes.stashEverything(in: project) } }
                .buttonStyle(.plain)
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
                .disabled(!hasChanges)
                .opacity(hasChanges ? 1 : 0.4)
                .help("Set every change aside, untracked files included. The commit message, if any, names the stash.")
        }
        .padding(.horizontal, Space.xs)
        .padding(.top, Space.m)
        .padding(.bottom, 2)
        .task(id: project.changesStatus) {
            stashes = (try? await project.app.git.stashes(at: project.changesRoot)) ?? []
        }
        .confirmationDialog(
            "Drop “\(pendingDrop?.message ?? "")”?",
            isPresented: .init(get: { pendingDrop != nil }, set: { if !$0 { pendingDrop = nil } }),
            presenting: pendingDrop
        ) { stash in
            Button("Drop Stash", role: .destructive) { Task { await project.changes.dropStash(stash, in: project) } }
        } message: { _ in
            Text("The changes it holds are thrown away.")
        }

        ForEach(stashes) { stash in
            StashRow(stash: stash) { pendingDrop = stash }
        }
    }
}

private struct StashRow: View {
    @Environment(ProjectModel.self) private var project
    let stash: GitStash
    let onDrop: () -> Void

    var body: some View {
        let changes = project.changes
        VStack(alignment: .leading, spacing: 2) {
            Text(stash.message).font(.fcBody).foregroundStyle(Palette.ink).lineLimit(1)
            HStack(spacing: Space.xs) {
                Text(stash.date, format: .relative(presentation: .named))
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button("Apply") { Task { await changes.applyStash(stash, removing: false, in: project) } }
                    .help("Bring the changes back and keep the stash")
                    .accessibilityLabel("Apply \(stash.message)")
                Button("Pop") { Task { await changes.applyStash(stash, removing: true, in: project) } }
                    .help("Bring the changes back and remove the stash")
                    .accessibilityLabel("Pop \(stash.message)")
                Button("Drop", action: onDrop)
                    .help("Throw the stash away")
                    .accessibilityLabel("Drop \(stash.message)")
            }
            .buttonStyle(.plain)
            .font(.fcCaption)
            .foregroundStyle(Palette.inkSecondary)
        }
        .padding(.horizontal, Space.xs)
        .padding(.vertical, 3)
        .contentShape(.rect)
        .onTapGesture { Task { await changes.showStash(stash, in: project) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Stash: \(stash.message)")
    }
}

extension ChangesModel {
    /// Carries on with the merge, rebase, cherry-pick or revert that stopped; says why if it stops again.
    func continueOperation(in project: ProjectModel) async {
        await run(project) { git in
            if case .stopped(_, let message) = try await git.continueOperation(at: project.changesRoot) {
                throw StashFailure(message: message)
            }
        }
    }

    /// Gives up the operation in progress and returns to where the branch was before it.
    func abortOperation(in project: ProjectModel) async {
        await run(project) { try await $0.abortOperation(at: project.changesRoot) }
    }
}

/// Says that a merge, rebase, cherry-pick or revert is in progress, with the two ways out.
struct OperationBanner: View {
    @Environment(ProjectModel.self) private var project
    @State private var state = GitOperationState.none
    @State private var isConfirmingAbort = false

    private var name: String {
        switch state {
        case .none: ""
        case .merging: "Merge"
        case .rebasing: "Rebase"
        case .cherryPicking: "Cherry-pick"
        case .reverting: "Revert"
        }
    }

    var body: some View {
        let hasConflicts = project.changesStatus?.entries.contains { $0.kind == .unmerged } ?? false
        // A stack rather than a group: an empty group would never run the task that finds the state.
        VStack(spacing: 0) {
            if state != .none {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("\(name) in progress").font(.fcBody.weight(.medium)).foregroundStyle(Palette.ink)
                    Text(
                        hasConflicts
                            ? "Resolve the conflicts below, then continue." : "Nothing is in the way: continue."
                    )
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    HStack(spacing: Space.xs) {
                        Button("Continue") { Task { await project.changes.continueOperation(in: project) } }
                            .disabled(hasConflicts)
                            .accessibilityLabel("Continue \(name.lowercased())")
                        Button("Abort") { isConfirmingAbort = true }
                            .accessibilityLabel("Abort \(name.lowercased())")
                    }
                    .buttonStyle(QuietButtonStyle())
                    .font(.fcCaption)
                }
                .padding(Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.needsInput.opacity(0.12))
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
            }
        }
        .task(id: project.changesStatus) {
            state = (try? await project.app.git.operationState(at: project.changesRoot)) ?? .none
        }
        .confirmationDialog("Abort the \(name.lowercased())?", isPresented: $isConfirmingAbort) {
            Button("Abort \(name)", role: .destructive) { Task { await project.changes.abortOperation(in: project) } }
        } message: {
            Text("The branch goes back to where it was before the \(name.lowercased()) started.")
        }
    }
}
