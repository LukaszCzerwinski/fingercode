import DesignSystem
import FingerCodeCore
import GitKit
import SwiftUI

/// The New Project window: a name, a place, and what the folder starts with. The folder is made, turned
/// into a repository if asked, optionally added to the workspace it was started from, and opened.
struct NewProjectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    /// Where the last project was made: the next one usually goes beside it.
    @AppStorage("newProjectParent") private var storedParent = ""
    @State private var name = ""
    @State private var parent = NewProjectView.defaultParent
    @State private var makesRepository = true
    @State private var addsReadme = true
    @State private var addsGitignore = true
    @State private var joinsWorkspace = true
    @State private var isWorking = false
    @State private var failure: String?
    @FocusState private var nameIsFocused: Bool

    /// `~/Developer` when the owner keeps one, else the home folder.
    static var defaultParent: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let developer = home.appendingPathComponent("Developer", isDirectory: true)
        return FileManager.default.fileExists(atPath: developer.path) ? developer : home
    }

    private var draft: NewProject {
        NewProject(name: name, parent: parent, addsReadme: addsReadme, addsGitignore: addsGitignore)
    }
    /// The open project this one was started from, whose workspace it may join.
    private var companion: URL? { model.newProjectCompanion }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("New Project").font(.fcTitle).foregroundStyle(Palette.ink)
            field("Name") {
                TextField("Project name", text: $name, prompt: Text("my-project"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .font(.fcCode)
                    .focused($nameIsFocused)
                    .disabled(isWorking)
                    .onSubmit(create)
                    .accessibilityLabel("Project name")
            }
            field("Location") {
                HStack(spacing: Space.s) {
                    Text((draft.trimmedName.isEmpty ? parent : draft.destination).path.abbreviatingHome)
                        .font(.fcCode)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Change…") {
                        if let url = model.chooseFolder(message: "Choose where to make the project", prompt: "Choose") {
                            parent = url
                        }
                    }
                    .buttonStyle(QuietButtonStyle())
                    .disabled(isWorking)
                    .accessibilityLabel("Change location")
                }
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Toggle("Create a Git repository", isOn: $makesRepository)
                Toggle("Add README.md", isOn: $addsReadme)
                Toggle("Add .gitignore", isOn: $addsGitignore)
                if let companion {
                    Toggle(
                        "Add to the workspace of \(workspaceName(of: companion))",
                        isOn: $joinsWorkspace
                    )
                    .help("Sessions of either project may then work in both folders")
                }
            }
            .toggleStyle(.checkbox)
            .font(.fcBody)
            .disabled(isWorking)

            if let message = failure ?? draft.problem {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.fcCaption)
                    .foregroundStyle(failure == nil ? Palette.needsInput : Palette.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { close() }
                    .buttonStyle(QuietButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button("Create Project") { create() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.canCreate || isWorking)
            }
        }
        .padding(Space.xl)
        .frame(width: 500)
        .background(Palette.canvas)
        .onAppear {
            if !storedParent.isEmpty, FileManager.default.fileExists(atPath: storedParent) {
                parent = URL(fileURLWithPath: storedParent, isDirectory: true)
            }
            nameIsFocused = true
        }
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).font(.fcCaption).foregroundStyle(Palette.inkSecondary)
            content()
        }
    }

    private func workspaceName(of project: URL) -> String {
        model.workspace(of: project)?.name ?? project.lastPathComponent
    }

    private func close() {
        model.newProjectCompanion = nil
        dismissWindow(id: WindowID.newProject)
    }

    private func create() {
        let draft = draft
        guard draft.canCreate, !isWorking else { return }
        isWorking = true
        failure = nil
        let git = model.git
        let makesRepository = makesRepository
        let companion = joinsWorkspace ? companion : nil
        Task {
            defer { isWorking = false }
            do {
                let folder = try await Task.detached { try draft.create() }.value
                // The folder stands even if git fails: say so rather than undo the owner's new folder.
                var gitFailure: String?
                if makesRepository {
                    do { try await git.initialize(at: folder) } catch { gitFailure = error.localizedDescription }
                }
                storedParent = draft.parent.path
                if let companion { model.link(companion, with: folder) }
                openWindow(id: WindowID.project, value: folder.asProjectURL.path)
                if let gitFailure {
                    failure = "The project was made, but git init failed: \(gitFailure)"
                } else {
                    name = ""
                    close()
                    dismissWindow(id: WindowID.welcome)
                }
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
