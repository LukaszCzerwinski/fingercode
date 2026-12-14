import DesignSystem
import GitKit
import SwiftUI

/// The sidebar: the project's files, or its uncommitted changes.
struct SidebarView: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app

    var body: some View {
        let sidebar = project.sidebar
        // Everything uncommitted in the workspace: the project's own repository and the others.
        let count = RepositoriesModel.changeCount(in: project.gitStatus) + project.repositories.changeCount
        let folders = app.linkedFolders(of: project.root)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                tab("Files", isOn: sidebar.mode == .files) { sidebar.mode = .files }
                tab(count > 0 ? "Changes  \(count)" : "Changes", isOn: sidebar.mode == .changes) {
                    sidebar.mode = .changes
                }
                tab("Search", isOn: sidebar.mode == .search) { sidebar.showSearch() }
                Spacer()
            }
            .padding(.horizontal, Space.s)
            .frame(height: 30)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
            switch sidebar.mode {
            case .files: FileTreeView()
            case .changes: ChangesView()
            case .search: ProjectSearchView()
            }
        }
        .task(id: folders) { await project.followWorkspaceRepositories() }
    }

    private func tab(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.fcCaption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(isOn ? Palette.ink : Palette.inkSecondary)
                .padding(.horizontal, Space.s)
                .frame(height: 30)
                .overlay(alignment: .bottom) { Rectangle().fill(isOn ? Palette.accent : .clear).frame(height: 2) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// What is staged and what is not, with the commit being written above them.
struct ChangesView: View {
    @Environment(ProjectModel.self) private var project
    @State private var pendingDiscard: GitStatus.Entry?
    @FocusState private var isWritingMessage: Bool

    var body: some View {
        let changes = project.changes
        let staged = ChangesModel.staged(in: project.changesStatus)
        let unstaged = ChangesModel.unstaged(in: project.changesStatus)
        VStack(spacing: 0) {
            RepositoryPicker()
            if project.changesStatus == nil {
                Text("This folder is not a git repository.")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(Space.l)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                OperationBanner()
                commitBox(canCommit: changes.canCommit(project.changesStatus))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ConflictsSection(entries: unstaged.filter { $0.kind == .unmerged })
                        section("Staged", staged, isStaged: true, allTitle: "Unstage All") {
                            await changes.unstageAll(in: project)
                        }
                        let open = unstaged.filter { $0.kind != .unmerged }
                        section("Not staged", open, isStaged: false, allTitle: "Stage All") {
                            await changes.stageAll(in: project)
                        }
                        if staged.isEmpty, unstaged.isEmpty {
                            Text("Nothing to commit. The work tree is clean.")
                                .font(.fcCaption)
                                .foregroundStyle(Palette.inkSecondary)
                                .padding(Space.m)
                        }
                        StashSection()
                        CommitHistory()
                    }
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, Space.xs)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Changes")
        .task(id: project.changesStatus) { await changes.reloadShown(in: project) }
        .confirmationDialog(
            pendingDiscard?.kind == .untracked
                ? "Delete \(pendingDiscard?.path ?? "")?" : "Discard the changes to \(pendingDiscard?.path ?? "")?",
            isPresented: .init(get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } }),
            presenting: pendingDiscard
        ) { entry in
            Button(entry.kind == .untracked ? "Delete File" : "Discard Changes", role: .destructive) {
                Task { await changes.discard(entry, in: project) }
            }
        } message: { _ in
            Text("This cannot be undone.")
        }
    }

    private func commitBox(canCommit: Bool) -> some View {
        @Bindable var changes = project.changes
        return VStack(alignment: .leading, spacing: Space.s) {
            TextEditor(text: $changes.message)
                .font(.fcBody)
                .scrollContentBackground(.hidden)
                .focused($isWritingMessage)
                .onChange(of: isWritingMessage, initial: true) { _, writing in
                    project.setCommandReturnField(.commitMessage, active: writing)
                }
                .onDisappear { project.setCommandReturnField(.commitMessage, active: false) }
                .frame(height: 64)
                .padding(4)
                .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
                .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
                .overlay(alignment: .topLeading) {
                    if changes.message.isEmpty {
                        Text("Commit message")
                            .font(.fcBody)
                            .foregroundStyle(Palette.inkTertiary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Commit message")
            HStack(spacing: Space.s) {
                Button(changes.amends ? "Amend Commit" : "Commit") { Task { await changes.commit(in: project) } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canCommit)
                    .opacity(canCommit ? 1 : 0.45)
                    // Only from the message: anywhere else in the window ⌘Return belongs to something else.
                    .keyboardShortcut(isWritingMessage ? CommandReturnField.shortcut : nil)
                    .help("Commit what is staged (⌘Return while writing the message)")
                Toggle("Amend", isOn: $changes.amends)
                    .font(.fcCaption)
                    .help("Replace the last commit instead of adding a new one")
                    .onChange(of: changes.amends) { Task { await changes.amendChanged(in: project) } }
                Spacer()
                if changes.isBusy { ProgressView().controlSize(.small) }
            }
            if let failure = changes.failure {
                Text(failure).font(.fcCaption).foregroundStyle(Palette.error).textSelection(.enabled)
            }
        }
        .padding(Space.s)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    @ViewBuilder
    private func section(
        _ title: String, _ entries: [GitStatus.Entry], isStaged: Bool, allTitle: String,
        all: @escaping () async -> Void
    ) -> some View {
        if !entries.isEmpty {
            HStack {
                Text("\(title.uppercased())  \(entries.count)")
                    .font(.code(size: 10))
                    .tracking(1)
                    .foregroundStyle(Palette.inkTertiary)
                Spacer()
                Button(allTitle) { Task { await all() } }
                    .buttonStyle(.plain)
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
            }
            .padding(.horizontal, Space.xs)
            .padding(.top, Space.s)
            .padding(.bottom, 2)
            // Ids unique in the whole lazy stack: a file with part of its change staged is in both sections,
            // and with the path alone as its id one of its two rows would not be drawn.
            ForEach(entries.map { (id: "\(isStaged ? "staged" : "not staged") \($0.path)", entry: $0) }, id: \.id) {
                ChangeRow(entry: $0.entry, isStaged: isStaged) { [entry = $0.entry] in pendingDiscard = entry }
            }
        }
    }
}

private struct ChangeRow: View {
    @Environment(ProjectModel.self) private var project
    let entry: GitStatus.Entry
    let isStaged: Bool
    let onDiscard: () -> Void
    @State private var isHovered = false

    /// One letter and its meaning, for this side (index or work tree) of the entry.
    private var state: (letter: String, word: String, color: Color) {
        if entry.kind == .untracked { return ("U", "untracked", Palette.success) }
        if entry.kind == .unmerged { return ("!", "conflicted", Palette.error) }
        switch isStaged ? entry.index : entry.worktree {
        case "A": return ("A", "added", Palette.success)
        case "D": return ("D", "deleted", Palette.error)
        case "R": return ("R", "renamed", Palette.accent)
        default: return ("M", "modified", Palette.accent)
        }
    }

    var body: some View {
        let changes = project.changes
        let isShown = changes.shown?.path == entry.path && changes.shown?.isStaged == isStaged
        let name = (entry.path as NSString).lastPathComponent
        let folder = (entry.path as NSString).deletingLastPathComponent
        HStack(spacing: 6) {
            Text(state.letter)
                .font(.code(size: 11).weight(.bold))
                .foregroundStyle(state.color)
                .frame(width: 12)
            Text(name.isEmpty ? entry.path : name).font(.fcBody).foregroundStyle(Palette.ink).lineLimit(1)
            Text(folder).font(.fcCaption).foregroundStyle(Palette.inkTertiary).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 0)
            if isHovered {
                if !isStaged {
                    button("arrow.uturn.backward", entry.kind == .untracked ? "Delete file" : "Discard changes") {
                        onDiscard()
                    }
                }
                button(isStaged ? "minus" : "plus", isStaged ? "Unstage" : "Stage") {
                    Task {
                        if isStaged {
                            await changes.unstage([entry.path], in: project)
                        } else {
                            await changes.stage([entry.path], in: project)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Space.xs)
        .frame(height: 24)
        .background(
            isShown ? Palette.accent.opacity(0.16) : (isHovered ? Palette.raised.opacity(0.6) : .clear),
            in: .rect(cornerRadius: 5)
        )
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture { Task { await changes.show(entry, staged: isStaged, in: project) } }
        .contextMenu {
            Button(isStaged ? "Unstage" : "Stage") {
                Task {
                    if isStaged {
                        await changes.unstage([entry.path], in: project)
                    } else {
                        await changes.stage([entry.path], in: project)
                    }
                }
            }
            if !isStaged {
                Button(entry.kind == .untracked ? "Delete File…" : "Discard Changes…", action: onDiscard)
            }
            Button("Open File") { project.open(project.changesRoot.appendingPathComponent(entry.path)) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.path), \(state.word), \(isStaged ? "staged" : "not staged")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { Task { await changes.show(entry, staged: isStaged, in: project) } }
    }

    private func button(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 20)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.inkSecondary)
        .help(title)
        .accessibilityLabel(title)
    }
}
