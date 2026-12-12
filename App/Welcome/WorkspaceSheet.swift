import DesignSystem
import FingerCodeCore
import SwiftUI

/// Makes a workspace of several folders at once, or changes one, from the start screen. Nothing is saved
/// until Create or Save; Cancel leaves everything as it was.
struct WorkspaceSheet: View {
    enum Mode: Identifiable {
        /// A new workspace, starting with these folders (none, or the project it was asked from).
        case create(folders: [String])
        case edit(UUID)

        var id: String {
            switch self {
            case .create(let folders): "create:" + folders.joined(separator: ":")
            case .edit(let id): "edit:" + id.uuidString
            }
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let mode: Mode

    @State private var name = ""
    @State private var tag = ProjectTag.blue
    @State private var folders: [String] = []
    /// Each folder's labels as typed, by path; parsed on Save.
    @State private var labels: [String: String] = [:]
    @State private var isDropTargeted = false
    @State private var isLoaded = false

    private var editedID: UUID? {
        if case .edit(let id) = mode { return id }
        return nil
    }

    private var isNew: Bool { editedID == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(isNew ? "New workspace" : "Edit workspace")
                    .font(.fcTitle)
                    .foregroundStyle(Palette.ink)
                Text(
                    "Projects that belong together, such as an app, its API and a shared library. A session "
                        + "started in one of them may also read and edit the others."
                )
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, Space.l)

            VStack(alignment: .leading, spacing: Space.m) {
                field("Name") {
                    TextField("Name", text: $name, prompt: Text(suggestedName))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Workspace name")
                }
                field("Colour") { colours }
            }
            .padding(.bottom, Space.l)

            folderList
            footer.padding(.top, Space.l)
        }
        .padding(Space.xl)
        .frame(width: 560)
        .background(Palette.canvas)
        .onAppear(perform: load)
    }

    // MARK: Parts

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text(title)
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .frame(width: 64, alignment: .leading)
            content()
        }
    }

    private var colours: some View {
        HStack(spacing: 6) {
            ForEach(ProjectTag.allCases, id: \.self) { candidate in
                Button {
                    tag = candidate
                } label: {
                    ProjectTagMark(tag: candidate, size: 16)
                        .padding(3)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(tag == candidate ? Palette.ink : .clear, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .help(candidate.title)
                .accessibilityLabel("Colour \(candidate.title)")
                .accessibilityAddTraits(tag == candidate ? .isSelected : [])
            }
        }
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
    }

    private var folderList: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text("Folders").font(.fcHeading).foregroundStyle(Palette.ink)
                Text(folders.isEmpty ? "" : "\(folders.count)")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                Spacer()
                addRecentMenu
                Button("Add Folders…", action: chooseFolders)
                    .buttonStyle(CompactButtonStyle())
            }
            Group {
                if folders.isEmpty {
                    VStack(spacing: Space.xs) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 20))
                            .foregroundStyle(Palette.inkTertiary)
                        Text("Drop project folders here, or add them with the buttons above.")
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(folders, id: \.self) { path in
                                WorkspaceFolderRow(path: path, editedID: editedID, labels: labelsBinding(for: path)) {
                                    folders.removeAll { $0 == path }
                                }
                            }
                        }
                        .padding(Space.xs)
                    }
                }
            }
            // One height, empty or full: the sheet does not jump as folders come and go.
            .frame(height: 176)
            .background(Palette.surface.opacity(0.6), in: .rect(cornerRadius: Radius.panel))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.panel)
                    .strokeBorder(
                        isDropTargeted ? Palette.accent : Palette.line,
                        style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: folders.isEmpty ? [4, 3] : []))
            )
            .dropDestination(for: URL.self) { urls, _ in
                add(urls)
                return true
            } isTargeted: {
                isDropTargeted = $0
            }
            Text(
                folders.count < 2
                    ? "A workspace holds two folders at least."
                    : "Labels belong to each project. A folder is in one workspace at most: one taken from "
                        + "another workspace moves here, with its labels."
            )
            .font(.fcCaption)
            .foregroundStyle(Palette.inkTertiary)
        }
    }

    /// Recent projects not chosen yet, one click each.
    private var addRecentMenu: some View {
        let chosen = Set(folders)
        let candidates = model.recents.map { $0.url.asProjectURL.path }.filter { !chosen.contains($0) }
        // Two folders of one name are told apart by the folder they are in.
        let names = candidates.map { ($0 as NSString).lastPathComponent }
        func title(_ path: String) -> String {
            let name = (path as NSString).lastPathComponent
            guard names.filter({ $0 == name }).count > 1 else { return name }
            return name + "  (" + ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent + ")"
        }
        return Menu("Add Recent") {
            ForEach(candidates, id: \.self) { path in
                Button {
                    adopt(path)
                } label: {
                    if let other = model.workspaces.workspace(containing: path), other.id != editedID {
                        Text("\(title(path))  —  in \(other.name)")
                    } else {
                        Text(title(path))
                    }
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(CompactButtonStyle())
        .fixedSize()
        .disabled(candidates.isEmpty)
    }

    private var footer: some View {
        HStack(spacing: Space.s) {
            if let editedID {
                Button("Dissolve Workspace") {
                    model.changeWorkspaces { $0.dissolve(editedID) }
                    dismiss()
                }
                .buttonStyle(QuietButtonStyle())
                .help("The folders stay where they are and stay in recent projects; they stop being a workspace")
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .buttonStyle(QuietButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button(isNew ? "Create Workspace" : "Save", action: save)
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(folders.count < 2)
                .opacity(folders.count < 2 ? 0.45 : 1)
        }
    }
}

extension WorkspaceSheet {
    /// The folders' shared parent ("Jim" for ~/Clients/Jim/web and ~/Clients/Jim/api), else the first folder.
    private var suggestedName: String {
        let parents = Set(folders.map { ($0 as NSString).deletingLastPathComponent })
        if parents.count == 1, let parent = parents.first, parent != "/",
            parent != FileManager.default.homeDirectoryForCurrentUser.path
        {
            return (parent as NSString).lastPathComponent
        }
        return folders.first.map { ($0 as NSString).lastPathComponent } ?? "Name"
    }

    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        switch mode {
        case .create(let start):
            for path in start { adopt(path) }
            // A colour no other workspace has yet, so the new one stands apart.
            let used = Set(model.workspaces.items.map(\.color))
            tag = ProjectTag.allCases.first { !used.contains($0) } ?? .blue
        case .edit(let id):
            guard let workspace = model.workspaces.items.first(where: { $0.id == id }) else { return }
            name = workspace.name
            tag = workspace.color
            for path in workspace.folders { adopt(path) }
        }
    }

    private func chooseFolders() {
        add(model.chooseFolders(message: "Choose the project folders of the workspace", prompt: "Add"))
    }

    /// Folders only, each once, in their real spelling (`/private/tmp`, not `/tmp`).
    private func add(_ urls: [URL]) {
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue
            else { continue }
            adopt(url.asProjectURL.path)
        }
    }

    /// Adds a folder once, with the labels it has in the workspace it is in now.
    private func adopt(_ path: String) {
        guard !folders.contains(path) else { return }
        folders.append(path)
        if labels[path] == nil, let current = model.workspaces.workspace(containing: path) {
            labels[path] = current.labels(of: path).joined(separator: ", ")
        }
    }

    private func labelsBinding(for path: String) -> Binding<String> {
        Binding {
            labels[path] ?? ""
        } set: {
            labels[path] = $0
        }
    }

    private func save() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = typed.isEmpty ? suggestedName : typed
        var parsed: [String: [String]] = [:]
        for path in folders {
            let words = Workspace.labels(from: labels[path] ?? "")
            if !words.isEmpty { parsed[path] = words }
        }
        if let editedID {
            model.changeWorkspaces { all in
                all.setFolders(folders, of: editedID)
                all.update(editedID) {
                    $0.name = finalName
                    $0.tag = tag
                    $0.projectLabels = parsed
                }
            }
        } else {
            model.changeWorkspaces { $0.create(name: finalName, tag: tag, folders: folders, projectLabels: parsed) }
        }
        dismiss()
    }
}

/// One chosen folder: its colour, name and place, whether it moves from another workspace, its labels,
/// and a way to take it out again.
private struct WorkspaceFolderRow: View {
    @Environment(AppModel.self) private var model
    let path: String
    let editedID: UUID?
    @Binding var labels: String
    let remove: () -> Void

    var body: some View {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let isMissing = !FileManager.default.fileExists(atPath: path)
        let other = model.workspaces.workspace(containing: path).flatMap { $0.id == editedID ? nil : $0 }
        HStack(spacing: Space.s) {
            ProjectTagMark(tag: model.tag(for: url)).opacity(isMissing ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent)
                    .font(.fcBody.weight(.medium))
                    .foregroundStyle(isMissing ? Palette.inkTertiary : Palette.ink)
                    .lineLimit(1)
                Text(url.deletingLastPathComponent().path.abbreviatingHome)
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: Space.s)
            if isMissing {
                Text("Folder not found").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
            } else if let other {
                Text("moves from \(other.name)").font(.fcCaption).foregroundStyle(Palette.warning).lineLimit(1)
            }
            TextField("Labels", text: $labels, prompt: Text("labels"))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .frame(width: 170)
                .help("Labels of \(url.lastPathComponent), separated by commas: backend, legacy")
                .accessibilityLabel("Labels of \(url.lastPathComponent), separated by commas")
            Button(action: remove) {
                Image(systemName: "minus.circle")
                    .foregroundStyle(Palette.inkSecondary)
                    .frame(width: 22, height: 22)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Take \(url.lastPathComponent) out of the workspace")
            .accessibilityLabel("Remove \(url.lastPathComponent)")
        }
        .padding(.horizontal, Space.s)
        .frame(height: 40)
        .help(path.abbreviatingHome)
    }
}

/// A small bordered button for the sheet's folder tools and the start screen's workspace cards.
struct CompactButtonStyle: ButtonStyle {
    var isProminent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.fcCaption.weight(.medium))
            .foregroundStyle(isProminent ? Palette.onAccent : (isEnabled ? Palette.ink : Palette.inkTertiary))
            .padding(.horizontal, Space.s)
            .frame(height: 22)
            .background(background(isPressed: configuration.isPressed), in: .rect(cornerRadius: Radius.control))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control).strokeBorder(isProminent ? .clear : Palette.line)
            )
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(.rect(cornerRadius: Radius.control))
    }

    private func background(isPressed: Bool) -> Color {
        if isProminent { return isPressed ? Palette.accent.opacity(0.8) : Palette.accent }
        return isPressed ? Palette.raised : Palette.canvas
    }
}
