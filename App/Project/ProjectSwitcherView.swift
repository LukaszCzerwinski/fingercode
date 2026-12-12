import AppKit
import DesignSystem
import FingerCodeCore
import SwiftUI

/// Moves between projects and workspaces from the keyboard. A workspace is one row; the places with a
/// window open come first, the one used last on top, so ⌃R ↩ goes back to where the user came from. Like
/// ⌘Tab, the shortcut pressed again with its modifier held moves down, and letting go goes there.
/// Return goes there; Option-Return adds a folder to this workspace.
struct ProjectSwitcherView: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @State private var highlighted = 0
    /// The modifiers held when the switcher came up; letting go of them after a second press goes.
    @State private var heldModifiers: NSEvent.ModifierFlags = []
    @State private var wasNudged = false
    @State private var monitor: Any?
    @FocusState private var isFocused: Bool
    let dismiss: () -> Void

    typealias Place = SwitchPlaces.Place

    private var places: [Place] {
        let list = SwitchPlaces(
            current: project.root.path,
            here: project.isWorkspaceWindow ? app.linkedFolders(of: project.root).map(\.path) : [],
            windows: app.openProjects.map { .init(root: $0.root.path, isWorkspaceWindow: $0.isWorkspaceWindow) },
            activeOrder: app.activeWindows, recents: app.recents, workspaces: app.workspaces.items,
            exists: { FileManager.default.fileExists(atPath: $0) },
            // One folder can be written two ways (/tmp and /private/tmp): it is listed once.
            canonical: { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path })
        return list.filtered(by: query)
    }

    private var shortcutText: String {
        (Shortcuts.currentDisplays()["Switch Project…"] ?? nil) ?? "the shortcut"
    }

    var body: some View {
        let places = places
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Image(systemName: "square.stack.3d.up").foregroundStyle(Palette.inkTertiary)
                TextField("Switch project", text: $query, prompt: Text("Workspace, project name or path"))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($isFocused)
                    .onSubmit { go(to: places, addingToWorkspace: NSEvent.modifierFlags.contains(.option)) }
                    .onKeyPress(.downArrow) { move(1, in: places) }
                    .onKeyPress(.upArrow) { move(-1, in: places) }
                    .onExitCommand(perform: dismiss)
            }
            .padding(.horizontal, Space.l)
            .frame(height: 44)
            Rectangle().fill(Palette.line).frame(height: 1)
            if places.isEmpty {
                Text(query.isEmpty ? "No other projects yet. Open a folder with ⌘O." : "Nothing matches “\(query)”.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.l)
            } else {
                list(places)
            }
            Rectangle().fill(Palette.line).frame(height: 1)
            footer(highlightedPlace: places.indices.contains(highlighted) ? places[highlighted] : nil)
        }
        .frame(width: 600)
        .background(Palette.surface, in: .rect(cornerRadius: Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
        .task {
            // Asked twice: when no text view had the keyboard before, the first request comes before
            // the field can take it and is dropped.
            isFocused = true
            try? await Task.sleep(for: .milliseconds(80))
            isFocused = true
        }
        .onAppear(perform: watchModifiers)
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        .onChange(of: project.switcherNudges) {
            _ = move(1, in: self.places)
            wasNudged = true
        }
        .onChange(of: query) { highlighted = 0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Switch project")
    }

    private func list(_ places: [Place]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // Rows are told apart by position, the same number `scrollTo` uses: with the place as
                    // identity too, a narrowed list kept showing the old first row.
                    ForEach(Array(places.enumerated()), id: \.offset) { offset, place in
                        if offset == 0 || places[offset - 1].group != place.group {
                            SwitchGroupHeading(group: place.group, isFirst: offset == 0)
                        }
                        SwitchPlaceRow(place: place, isHighlighted: offset == highlighted)
                            .id(offset)
                            .onTapGesture {
                                highlighted = offset
                                go(to: places, addingToWorkspace: NSEvent.modifierFlags.contains(.option))
                            }
                            .accessibilityAction {
                                highlighted = offset
                                go(to: places, addingToWorkspace: false)
                            }
                            .accessibilityActions {
                                if case .folder = place.kind, place.group != .here {
                                    Button("Add to This Workspace") {
                                        highlighted = offset
                                        go(to: places, addingToWorkspace: true)
                                    }
                                }
                            }
                    }
                }
                .padding(Space.xs)
            }
            .frame(maxHeight: 380)
            .onChange(of: highlighted) { _, row in proxy.scrollTo(row) }
        }
    }

    private func footer(highlightedPlace place: Place?) -> some View {
        HStack(spacing: Space.l) {
            Text(actionHint(for: place))
            Spacer(minLength: Space.s)
            Text(
                wasNudged && !heldModifiers.isEmpty
                    ? "let go to open"
                    : "\(shortcutText) again: next"
            )
        }
        .font(.fcCaption)
        .foregroundStyle(Palette.inkTertiary)
        .padding(.horizontal, Space.l)
        .frame(height: 28)
    }

    private func actionHint(for place: Place?) -> String {
        guard let place else { return "" }
        switch place.kind {
        case .workspace:
            return place.window == nil ? "↩ open the workspace" : "↩ go to the workspace"
        case .folder:
            if place.group == .here { return "↩ show it in the explorer" }
            return "↩ go to the project     ⌥↩ add it to this workspace"
        }
    }

    private func move(_ delta: Int, in places: [Place]) -> KeyPress.Result {
        guard !places.isEmpty else { return .handled }
        highlighted = (highlighted + delta + places.count) % places.count
        return .handled
    }

    /// Opened by a shortcut still held: letting go of it after pressing it again goes to the row.
    private func watchModifiers() {
        heldModifiers = NSEvent.modifierFlags.intersection([.control, .option, .command])
        guard !heldModifiers.isEmpty, monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            if !heldModifiers.isEmpty, event.modifierFlags.isDisjoint(with: heldModifiers) {
                heldModifiers = []
                if wasNudged { go(to: places, addingToWorkspace: false) }
            }
            return event
        }
    }

    private func go(to places: [Place], addingToWorkspace: Bool) {
        guard places.indices.contains(highlighted) else { return }
        let place = places[highlighted]
        let window = place.window.flatMap { root in app.openProjects.first { $0.root.path == root } }
        switch place.kind {
        case .workspace(let workspace):
            if let window {
                window.bringWindowToFront()
            } else if let home = workspace.home(exists: { FileManager.default.fileExists(atPath: $0) }) {
                app.openInWorkspaceWindows([URL(fileURLWithPath: home, isDirectory: true)], using: openWindow)
            }
        case .folder(let path):
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            if addingToWorkspace, place.group != .here {
                app.link(project.root, with: folder)
                if !project.linked.isOpen(folder) { project.linked.toggle(folder) }
            } else if place.group == .here {
                // Already part of this window: its files come into view here.
                project.reveal(folder)
            } else if place.memberOf == nil, let window {
                // Its own window, also when it is one folder of a workspace opened alone.
                window.bringWindowToFront()
            } else {
                app.openInWorkspaceWindows([folder], using: openWindow)
            }
        }
        dismiss()
    }
}

private struct SwitchGroupHeading: View {
    let group: SwitchPlaces.Place.Group
    let isFirst: Bool

    private var title: String {
        switch group {
        case .open: "Open"
        case .recent: "Recent"
        case .here: "In this workspace"
        }
    }

    var body: some View {
        Text(title)
            .font(.fcCaption.weight(.semibold))
            .foregroundStyle(Palette.inkTertiary)
            .padding(.horizontal, Space.m)
            .padding(.top, isFirst ? Space.xs : Space.s)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SwitchPlaceRow: View {
    @Environment(AppModel.self) private var app
    let place: SwitchPlaces.Place
    let isHighlighted: Bool

    /// The window showing the place, for its sessions.
    private var window: ProjectModel? {
        place.window.flatMap { root in app.openProjects.first { $0.root.path == root } }
    }

    private var note: String {
        switch place.group {
        case .here: return "in this window"
        case .open:
            let running = window?.sessions.runningClaudeCount ?? 0
            let waiting = window?.sessions.needsInputCount ?? 0
            if waiting > 0 { return "open  ·  \(waiting) waiting for you" }
            if running > 0 { return "open  ·  \(running) \(running == 1 ? "session" : "sessions") running" }
            return "open"
        case .recent:
            return place.lastOpened?.formatted(.relative(presentation: .named)) ?? "not opened yet"
        }
    }

    private var noteColor: Color {
        if place.group == .open, (window?.sessions.needsInputCount ?? 0) > 0 { return Palette.needsInput }
        return Palette.inkTertiary
    }

    var body: some View {
        HStack(spacing: Space.s) {
            switch place.kind {
            case .workspace(let workspace): workspaceLabel(workspace)
            case .folder(let path): folderLabel(URL(fileURLWithPath: path, isDirectory: true))
            }
            Spacer(minLength: Space.s)
            Text(note).font(.fcCaption).foregroundStyle(noteColor).lineLimit(1)
        }
        .padding(.horizontal, Space.m)
        // A folder found inside a workspace hangs under it.
        .padding(.leading, place.memberOf == nil ? 0 : Space.l)
        .frame(height: 30)
        .background(isHighlighted ? Palette.accent.opacity(0.22) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : .isButton)
    }

    private func workspaceLabel(_ workspace: Workspace) -> some View {
        HStack(spacing: Space.s) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 11))
                .foregroundStyle(Palette.tag(workspace.color.rawValue))
                .frame(width: 9)
                .accessibilityHidden(true)
            Text(workspace.name).font(.fcBody.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
            Text(workspace.folders.map { ($0 as NSString).lastPathComponent }.joined(separator: " · "))
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func folderLabel(_ folder: URL) -> some View {
        HStack(spacing: Space.s) {
            ProjectTagMark(tag: app.tag(for: folder))
            Text(folder.lastPathComponent).font(.fcBody).foregroundStyle(Palette.ink).lineLimit(1)
            Text(folder.deletingLastPathComponent().path.abbreviatingHome)
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
                .lineLimit(1)
                .truncationMode(.head)
            // A folder of a workspace opened alone says which workspace it belongs to.
            if place.memberOf == nil, place.group != .here, let workspace = app.workspace(of: folder) {
                HStack(spacing: 4) {
                    ProjectTagMark(tag: workspace.color, size: 7)
                    Text(workspace.name).font(.fcCaption).foregroundStyle(Palette.inkSecondary).lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Palette.raised, in: .capsule)
            }
        }
    }

    private var accessibilityText: String {
        switch place.kind {
        case .workspace(let workspace):
            let count = workspace.folders.count
            return "Workspace \(workspace.name), \(count) \(count == 1 ? "project" : "projects"), \(note)"
        case .folder(let path):
            let name = (path as NSString).lastPathComponent
            let workspace = app.workspace(of: URL(fileURLWithPath: path)).map { ", workspace \($0.name)" } ?? ""
            return "\(name), \(note)\(workspace)"
        }
    }
}

extension ProjectModel {
    /// Shows the project switcher; when it is already showing, moves its highlight down one row.
    func showProjectSwitcher() {
        if quickOpen == .projects {
            switcherNudges += 1
        } else {
            quickOpen = .projects
        }
    }

    /// Closes Go to File or the project switcher and hands the keyboard back to the editor, so that
    /// typing goes on where it was.
    func closeOverlayToEditor() {
        quickOpen = nil
        // A page being read (a Markdown preview) has no cursor to go back to.
        if let document = activeDocument, !(document.hasPreview && document.showsPreview) {
            document.wantsFocus = true
        }
    }
}
