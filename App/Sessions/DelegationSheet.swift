import ClaudeBridge
import DesignSystem
import FingerCodeCore
import GitKit
import SwiftUI

/// "Delegate": hand a task to a new session, in the project folder or in a git work tree of its own.
struct DelegationSheet: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var draft: DelegationDraft
    @State private var isStarting = false
    @State private var failure: String?
    @State private var baseBranch: String?
    /// Whether the chosen folder is a git repository; true until asked, so the choice is not greyed for a moment.
    @State private var isRepository = true
    @FocusState private var taskIsFocused: Bool

    /// The models the installed Claude Code puts up front, by what `--model` takes; the well-known
    /// aliases when it could not be asked.
    private var models: [String] {
        let listed = app.claudeCode.models.filter { !$0.isDefault && !$0.isOlder }.map(\.value)
        return listed.isEmpty ? ClaudeLaunch.modelAliases.reversed() : listed
    }

    private var branchProblem: String? {
        guard draft.place == .newWorktree else { return nil }
        let branch = draft.branch.trimmingCharacters(in: .whitespaces)
        if branch.isEmpty { return "Name the branch the work tree will be on." }
        return GitClient.isValidBranchName(branch) ? nil : "Git does not accept this as a branch name."
    }

    private var canStart: Bool { !draft.trimmedTask.isEmpty && branchProblem == nil && !isStarting }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Delegate a task").font(.fcTitle).foregroundStyle(Palette.ink)
                Text("A new Claude Code session starts with the task as its first prompt.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
            }
            field("Task") {
                TextEditor(text: $draft.task)
                    .font(.fcCode)
                    .scrollContentBackground(.hidden)
                    .padding(Space.s)
                    .frame(minHeight: 130, idealHeight: 170)
                    .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
                    .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
                    .focused($taskIsFocused)
                    .accessibilityLabel("Task")
            }
            let folders = project.app.linkedFolders(of: project.root)
            if !folders.isEmpty {
                field("Project") {
                    Picker("Project", selection: $draft.folderPath) {
                        Text("\(project.root.lastPathComponent)  (this window)").tag(String?.none)
                        ForEach(folders, id: \.path) { Text($0.lastPathComponent).tag(String?.some($0.path)) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 280, alignment: .leading)
                    .accessibilityLabel("Project of the workspace")
                }
            }
            field("Where") {
                Picker("Where", selection: $draft.place) {
                    Text("In the project folder").tag(DelegationDraft.Place.projectFolder)
                    Text("In a new git work tree").tag(DelegationDraft.Place.newWorktree)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .disabled(!isRepository)
                if !isRepository {
                    note("This folder is not a git repository, so there is no work tree to create.")
                } else if draft.place == .newWorktree {
                    worktreeFields
                }
            }
            field("How") { howFields }
            if let failure {
                Text(failure).font(.fcCaption).foregroundStyle(Palette.error).textSelection(.enabled)
            }
            HStack {
                if isStarting { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Delegate") { start() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canStart)
            }
        }
        .padding(Space.xl)
        .frame(width: 560)
        .background(Palette.surface)
        .onAppear { taskIsFocused = true }
        .onChange(of: draft.task) { followTask() }
        .onChange(of: draft.place) { followTask() }
        .task(id: draft.folderPath) {
            let base = draft.folderPath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? project.root
            let head = await project.app.git.head(at: base)
            isRepository = head != nil
            baseBranch = head.flatMap { $0.isDetached ? nil : $0.name }
            if !isRepository { draft.place = .projectFolder }
        }
    }

    @ViewBuilder private var worktreeFields: some View {
        HStack(spacing: Space.s) {
            Text("Branch").font(.fcCaption).foregroundStyle(Palette.inkSecondary)
            TextField("Branch", text: branchBinding, prompt: Text("task/short-name"))
                .accessibilityLabel("Branch")
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .font(.fcCode)
        }
        if let branchProblem {
            note(branchProblem)
        } else {
            let base = draft.folderPath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? project.root
            let directory = Delegation.worktreeDirectory(forProject: base, branch: draft.branch)
            note("From \(baseBranch ?? "the current commit"), at \(directory.path.abbreviatingHome)")
        }
    }

    @ViewBuilder private var howFields: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.m, verticalSpacing: Space.s) {
            GridRow {
                howLabel("Model")
                HStack(spacing: Space.s) {
                    TextField("Model", text: $draft.model, prompt: Text("Your default"))
                        .accessibilityLabel("Model")
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .font(.fcCode)
                        .frame(width: 200)
                    Menu("Choose") {
                        Button("Your default") { draft.model = "" }
                        ForEach(models, id: \.self) { model in Button(model) { draft.model = model } }
                    }
                    .fixedSize()
                }
            }
            GridRow {
                howLabel("Permissions")
                Picker("Permissions", selection: $draft.permissionMode) {
                    Text("Your default").tag(ClaudeLaunch.PermissionMode?.none)
                    ForEach(app.claudeCode.permissionModes, id: \.self) { mode in
                        Text(mode.title).tag(ClaudeLaunch.PermissionMode?.some(mode))
                    }
                }
                .labelsHidden()
                .frame(width: 200, alignment: .leading)
            }
            GridRow {
                howLabel("Effort")
                Picker("Effort", selection: $draft.effort) {
                    Text("Your default").tag(ClaudeLaunch.Effort?.none)
                    ForEach(app.claudeCode.efforts, id: \.self) { effort in
                        Text(effort.title).tag(ClaudeLaunch.Effort?.some(effort))
                    }
                }
                .labelsHidden()
                .frame(width: 200, alignment: .leading)
            }
        }
        .font(.fcBody)
        Toggle("Start in the background, keep the current session in front", isOn: $draft.opensInBackground)
            .font(.fcBody)
    }

    private func howLabel(_ title: String) -> some View {
        Text(title).font(.fcCaption).foregroundStyle(Palette.inkSecondary).gridColumnAlignment(.leading)
    }

    /// The branch field; typing in it stops the name from following the task.
    private var branchBinding: Binding<String> {
        Binding(
            get: { draft.branch },
            set: {
                draft.branch = $0
                draft.branchFollowsTask = $0.isEmpty
            })
    }

    private func followTask() {
        guard draft.place == .newWorktree, draft.branchFollowsTask else { return }
        draft.branch = draft.suggestedBranch
    }

    private func start() {
        isStarting = true
        failure = nil
        Task {
            do {
                try await project.delegate(draft)
                dismiss()
            } catch {
                failure = error.localizedDescription
                isStarting = false
            }
        }
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title).font(.fcCaption).foregroundStyle(Palette.inkSecondary)
            content()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.fcCaption)
            .foregroundStyle(Palette.inkSecondary)
            .lineLimit(2)
            .truncationMode(.middle)
    }
}
