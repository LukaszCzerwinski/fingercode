import DesignSystem
import GitKit
import SwiftUI

struct CloneSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onCloned: (URL) -> Void

    @State private var remote = ""
    @State private var parent = FileManager.default.homeDirectoryForCurrentUser
    @State private var isCloning = false
    @State private var failure: String?

    private var folderName: String? { GitClient.defaultFolderName(forRemote: remote) }
    private var destination: URL? { folderName.map { parent.appendingPathComponent($0, isDirectory: true) } }
    /// Known to be missing: false while the tools are still being looked for.
    private var gitIsMissing: Bool { model.tool(.git)?.isInstalled == false }
    private var destinationExists: Bool {
        destination.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Clone repository")
                .font(.fcTitle)
                .foregroundStyle(Palette.ink)

            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Repository URL").font(.fcCaption).foregroundStyle(Palette.inkSecondary)
                TextField("Repository URL", text: $remote, prompt: Text("git@github.com:owner/repo.git"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .font(.fcCode)
                    .disabled(isCloning)
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Clone into").font(.fcCaption).foregroundStyle(Palette.inkSecondary)
                HStack(spacing: Space.s) {
                    Text((destination ?? parent).path.abbreviatingHome)
                        .font(.fcCode)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Change…") {
                        if let url = model.chooseFolder(message: "Choose where to put the clone", prompt: "Choose") {
                            parent = url
                        }
                    }
                    .disabled(isCloning)
                }
            }

            if gitIsMissing {
                HStack(spacing: Space.s) {
                    Label("Cloning needs Git, which is not installed.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.needsInput)
                    ToolSetupButton(title: "Install…").buttonStyle(.plain).foregroundStyle(Palette.accent)
                }
                .font(.fcCaption)
            } else if destinationExists {
                Label("A folder with this name already exists there.", systemImage: "exclamationmark.triangle")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.needsInput)
            } else if let failure {
                Text(failure)
                    .font(.fcCode)
                    .foregroundStyle(Palette.error)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if isCloning {
                    ProgressView().controlSize(.small)
                    Text("Cloning…").font(.fcCaption).foregroundStyle(Palette.inkSecondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isCloning)
                Button("Clone") { clone() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(destination == nil || destinationExists || isCloning || gitIsMissing)
            }
        }
        .padding(Space.xl)
        .frame(width: 480)
    }

    private func clone() {
        guard let destination else { return }
        isCloning = true
        failure = nil
        let remote = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        let git = model.git
        Task {
            do {
                try await git.clone(remote, into: destination)
                dismiss()
                onCloned(destination)
            } catch {
                failure = error.localizedDescription
            }
            isCloning = false
        }
    }
}
