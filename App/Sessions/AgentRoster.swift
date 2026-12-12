import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// How the active session is shown: as numbered steps, or as its terminal.
enum AgentViewMode {
    /// Remembered across sessions and launches: picking an agent shows it the way the last one was shown.
    static let settingKey = "agentPanelShowsSteps"
    /// Until the user picks the terminal, a session is shown as steps.
    static let startsWithSteps = true
}

/// The agents of a project, one per row: who is working, on what, who is waiting for you, and how full
/// each one's context is. A session that was delegated sits under the one that delegated it.
struct AgentRoster: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @AppStorage(AgentViewMode.settingKey) private var showsSteps = AgentViewMode.startsWithSteps

    /// Which side of the open session's panel this is.
    enum Part { case upper, lower }
    let part: Part
    /// Folders whose sessions are folded away, by path. Shared by both parts.
    @Binding var folded: Set<String>

    /// The sessions of one folder of the workspace, each followed by the sessions it delegated to.
    struct Group: Identifiable {
        let folder: URL
        let rows: [(tab: SessionTab, depth: Int)]
        var id: String { folder.path }
    }

    /// Sessions by the folder they belong to: the project first, then the workspace's folders in their
    /// order. A session in a work tree belongs to the folder the work tree was made from. A delegated
    /// session whose parent sits in another folder is listed at the top of its own.
    private var groups: [Group] {
        let tabs = project.sessions.claudeTabs
        var byFolder: [String: [SessionTab]] = [:]
        for tab in tabs { byFolder[tab.lineage?.folderPath ?? project.root.path, default: []].append(tab) }
        let known = [project.root] + app.linkedFolders(of: project.root)
        let others = byFolder.keys.filter { path in !known.contains { $0.path == path } }.sorted()
        return (known + others.map { URL(fileURLWithPath: $0, isDirectory: true) }).compactMap { folder in
            guard let members = byFolder[folder.path] else { return nil }
            let byID = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0) })
            let rows = Delegation.tree(members.map { (id: $0.id, parent: $0.lineage?.parentTabID) })
                .compactMap { node in byID[node.id].map { (tab: $0, depth: node.depth) } }
            return Group(folder: folder, rows: rows)
        }
    }

    /// One line of the roster: a folder's heading, or a session.
    private enum Item: Identifiable {
        case heading(Group)
        case row(SessionTab, depth: Int)

        var id: String {
            switch self {
            case .heading(let group): "folder " + group.id
            case .row(let tab, _): tab.id.uuidString
            }
        }

        var height: CGFloat {
            switch self {
            case .heading: GroupHeading.height
            case .row: AgentRow.height
            }
        }
    }

    /// The lines of this part. The roster opens like a drawer at the session on screen: the lines down
    /// to and including that session are the upper part, the session's own panel follows, and the
    /// lines after it are the lower part. With no session on screen everything is in the upper part.
    private var items: [Item] {
        let groups = groups
        // One folder needs no heading; in a workspace the headings say whose agent is whose.
        let showsHeadings = groups.count > 1 || groups.contains { $0.folder.path != project.root.path }
        var all: [Item] = []
        for group in groups {
            if showsHeadings { all.append(.heading(group)) }
            if !(showsHeadings && folded.contains(group.id)) {
                all += group.rows.map { .row($0.tab, depth: $0.depth) }
            }
        }
        let open = all.firstIndex { item in
            if case .row(let tab, _) = item { isSelected(tab) } else { false }
        }
        switch part {
        case .upper: return open.map { Array(all[...$0]) } ?? all
        case .lower: return open.map { Array(all[($0 + 1)...]) } ?? []
        }
    }

    var body: some View {
        let items = items
        let height = items.reduce(0) { $0 + $1.height }
        // Whichever part it is, the open session stays in view and its panel keeps most of the room.
        let limit = AgentRow.height * (part == .upper ? 4.5 : 3.5)
        VStack(spacing: 0) {
            if part == .upper { header }
            if !items.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(items) { item in
                            switch item {
                            case .heading(let group):
                                GroupHeading(
                                    group: group, isFolded: folded.contains(group.id),
                                    toggle: { folded.formSymmetricDifference([group.id]) },
                                    newSession: { newSession(in: group.folder) })
                            case .row(let tab, let depth):
                                AgentRow(
                                    tab: tab, depth: depth, isSelected: isSelected(tab),
                                    onSelect: { select(tab) })
                            }
                        }
                    }
                }
                // The upper part ends with the open session: scrolled, it is that end which shows.
                .defaultScrollAnchor(part == .upper ? .bottom : .top)
                .frame(maxHeight: min(height, limit))
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: part == .upper ? .bottom : .top) {
            if part == .upper || !items.isEmpty { Rectangle().fill(Palette.line).frame(height: 1) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(part == .upper ? "Agents" : "More agents")
    }

    private var header: some View {
        let navigator = project.navigator
        let historyIsOpen = navigator.isShowingHistory && navigator.openSession == nil
        return HStack(spacing: 2) {
            Text("AGENTS")
                .font(.code(size: 10))
                .tracking(1.2)
                .foregroundStyle(Palette.inkTertiary)
            Spacer()
            iconButton("arrow.triangle.branch", "Delegate a task to a new agent (⇧⌘D)", "Delegate task") {
                project.beginDelegation()
            }
            iconButton(
                "square.and.arrow.down", "Import sessions from Claude Code: conversations saved for this project",
                "Import sessions from Claude Code"
            ) {
                project.sessions.isImporting = true
            }
            iconButton("powerplug", "MCP servers and connectors of sessions here", "MCP servers") {
                project.mcp.isShowing = true
            }
            iconButton(
                "clock.arrow.circlepath", "Past sessions of this project (⇧⌘Y)", "Session history",
                isOn: historyIsOpen
            ) {
                if historyIsOpen {
                    navigator.isShowingHistory = false
                } else {
                    navigator.close()
                    navigator.isShowingHistory = true
                }
            }
            let folders = app.linkedFolders(of: project.root)
            if folders.isEmpty {
                iconButton("plus", "New Claude session (⌘T)", "New Claude session (⌘T)") { newSession(in: nil) }
            } else {
                // With a workspace, the new session is given a folder to run in.
                Menu {
                    Button("In \(project.root.lastPathComponent)  (This Project, ⌘T)") { newSession(in: nil) }
                    Divider()
                    ForEach(folders, id: \.path) { folder in
                        Button("In \(folder.lastPathComponent)") { newSession(in: folder) }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.inkSecondary)
                        .frame(width: 26, height: 26)
                        .contentShape(.rect)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("New Claude session: choose the folder of the workspace it runs in (⌘T starts one here)")
                .accessibilityLabel("New Claude session, choose folder")
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.xs)
        .frame(height: 30)
    }

    private func newSession(in folder: URL?) {
        if let folder { project.sessions.newClaudeSession(in: folder) } else { project.sessions.newClaudeSession() }
        if let folder { folded.remove(folder.path) }
    }

    private func iconButton(
        _ symbol: String, _ help: String, _ label: String, isOn: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isOn ? Palette.accent : Palette.inkSecondary)
                .frame(width: 26, height: 26)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// A row is selected while its session is what the panel shows, as steps or as a terminal.
    private func isSelected(_ tab: SessionTab) -> Bool {
        guard tab.id == project.sessions.activeClaudeID else { return false }
        let navigator = project.navigator
        return !navigator.isShowingHistory || navigator.openSession?.id == tab.currentSessionID
    }

    private func select(_ tab: SessionTab) {
        project.sessions.select(tab)
        // A session from last time carries on when it is picked, without a second click.
        if tab.isWaitingToResume, Preferences.resumesSessions { project.sessions.resume(tab) }
        project.showActiveSession(asSteps: showsSteps)
    }
}

extension SessionTab {
    /// The session's state in a word or two, as a roster row shows it.
    var stateWords: String {
        if isWaitingToResume { return "paused" }
        guard isRunning else { return "ended" }
        switch activity.status {
        case .unknown: return "ready"
        case .idle: return "idle"
        case .working: return "working"
        case .needsInput: return "needs you"
        case .doneUnread: return "done"
        case .error: return "error"
        case .ended: return "ended"
        }
    }

    var needsAttention: Bool {
        guard isRunning else { return false }
        switch activity.status {
        case .needsInput, .doneUnread, .error: return true
        default: return false
        }
    }
}
