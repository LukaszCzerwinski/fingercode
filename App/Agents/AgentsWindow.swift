import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// Every Claude session of every open project in one place: who is working, who is waiting for an answer,
/// how full each context is. The desk for running several sessions side by side.
struct AgentsWindow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow

    private var waitingCount: Int { app.openProjects.reduce(0) { $0 + $1.sessions.needsInputCount } }
    private var runningCount: Int { app.openProjects.reduce(0) { $0 + $1.sessions.runningClaudeCount } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Palette.line).frame(height: 1)
            if app.openProjects.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.xl) {
                        // Workspaces first, each with its open projects together; then projects on their own.
                        ForEach(groups, id: \.id) { group in
                            if let workspace = group.workspace {
                                AgentsWorkspaceHeader(workspace: workspace, openCount: group.projects.count)
                            }
                            ForEach(group.projects, id: \.root.path) { project in
                                AgentsProjectSection(project: project)
                                    .padding(.leading, group.workspace == nil ? 0 : Space.l)
                            }
                        }
                    }
                    .padding(Space.xl)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 360)
        .background(Palette.canvas)
        .navigationTitle("Agents")
    }

    private struct Group {
        var id: String
        var workspace: Workspace?
        var projects: [ProjectModel]
    }

    private var groups: [Group] {
        var byWorkspace: [UUID: Group] = [:]
        var order: [UUID] = []
        var alone: [ProjectModel] = []
        for project in app.openProjects {
            guard let workspace = app.workspace(of: project.root) else {
                alone.append(project)
                continue
            }
            if byWorkspace[workspace.id] == nil { order.append(workspace.id) }
            byWorkspace[workspace.id, default: Group(id: workspace.id.uuidString, workspace: workspace, projects: [])]
                .projects.append(project)
        }
        return order.compactMap { byWorkspace[$0] }
            + (alone.isEmpty ? [] : [Group(id: "alone", workspace: nil, projects: alone)])
    }

    private var header: some View {
        HStack(spacing: Space.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Agents").font(.fcTitle).foregroundStyle(Palette.ink)
                Text(summary).font(.fcCaption).foregroundStyle(Palette.inkSecondary)
            }
            Spacer()
            UsageStatusItem()
                .font(.fcCaption)
                .monospacedDigit()
                .foregroundStyle(Palette.inkSecondary)
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.m)
        .background(Palette.surface)
    }

    private var summary: String {
        let projects = app.openProjects.count
        var parts = ["\(runningCount) running in \(projects) project\(projects == 1 ? "" : "s")"]
        if waitingCount > 0 { parts.append("\(waitingCount) waiting for you") }
        return parts.joined(separator: " · ")
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("No project is open").font(.fcHeading).foregroundStyle(Palette.ink)
            Text("Sessions from every open project appear here, grouped by project.")
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
            Button("Open Folder…") {
                if let url = app.chooseFolder() { openWindow(id: WindowID.project, value: url.asProjectURL.path) }
            }
            .buttonStyle(PrimaryButtonStyle())
            Button("New Project…") {
                app.newProjectCompanion = nil
                openWindow(id: WindowID.newProject)
            }
            .buttonStyle(QuietButtonStyle())
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The line over a workspace's projects: its colour and name.
private struct AgentsWorkspaceHeader: View {
    let workspace: Workspace
    let openCount: Int

    var body: some View {
        HStack(spacing: Space.s) {
            ProjectTagMark(tag: workspace.color, size: 12)
            Text(workspace.name).font(.fcTitle).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer()
            Text("\(openCount) of \(workspace.folders.count) open")
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
        }
        .padding(.bottom, -Space.s)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Workspace \(workspace.name)")
        .accessibilityAddTraits(.isHeader)
    }
}

private struct AgentsProjectSection: View {
    @Environment(AppModel.self) private var app
    let project: ProjectModel

    private let columns = [GridItem(.adaptive(minimum: 300, maximum: 520), spacing: Space.m, alignment: .top)]

    var body: some View {
        let tabs = project.sessions.claudeTabs
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                ProjectTagMark(tag: app.tag(for: project.root), size: 11)
                Text(project.root.lastPathComponent).font(.fcHeading).foregroundStyle(Palette.ink)
                ProjectLabelChips(labels: app.labels(of: project.root), limit: 4, fontSize: 10.5)
                if let branch = project.gitStatus?.branch {
                    Label(branch, systemImage: "arrow.triangle.branch")
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkSecondary)
                }
                // Inside a named workspace the header above already says what belongs together.
                let links = app.workspace(of: project.root) == nil ? app.linkedFolders(of: project.root) : []
                if !links.isEmpty {
                    Label(links.map(\.lastPathComponent).joined(separator: ", "), systemImage: "link")
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkTertiary)
                        .lineLimit(1)
                        .help("Linked folders")
                }
                Spacer()
                Button("New Session") {
                    project.sessions.panels.claudeVisible = true
                    project.navigator.isShowingHistory = false
                    project.sessions.newClaudeSession()
                    project.bringWindowToFront()
                }
                .buttonStyle(QuietButtonStyle())
            }
            if tabs.isEmpty {
                Text("No sessions in this project.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkTertiary)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: Space.m) {
                    ForEach(tabs) { tab in AgentCard(project: project, tab: tab) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Project \(project.root.lastPathComponent)")
    }
}

/// One session: status, what it was last asked, how long it has been at it, its context, and what to do.
private struct AgentCard: View {
    @Environment(AppModel.self) private var app
    let project: ProjectModel
    let tab: SessionTab

    private var statusText: String {
        if tab.isWaitingToResume { return "Not resumed" }
        return tab.isRunning ? tab.activity.status.label : "Ended"
    }

    private var isWorking: Bool { tab.isRunning && tab.activity.status.isWorking }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                StatusDot(tab.statusColor, isPulsing: isWorking)
                Text(tab.title).font(.fcHeading).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: Space.s)
                Text(statusText).font(.fcCaption).foregroundStyle(tab.statusColor)
                if isWorking, let since = tab.workingSince {
                    Text(since, style: .timer).font(.fcCaption).monospacedDigit().foregroundStyle(Palette.inkSecondary)
                }
            }
            Text(tab.lastPrompt ?? "No prompt yet")
                .font(.fcBody)
                .foregroundStyle(tab.lastPrompt == nil ? Palette.inkTertiary : Palette.inkSecondary)
                .lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Space.m) {
                if let usage = tab.contextUsage { ContextMeter(usage: usage, showsTokens: true) }
                if let report = tab.statusReport {
                    if let model = report.modelName {
                        Text(model).font(.fcCaption).foregroundStyle(Palette.inkTertiary).lineLimit(1)
                    }
                    if let added = report.linesAdded, let removed = report.linesRemoved, added + removed > 0 {
                        Text("+\(added) −\(removed)")
                            .font(.fcCaption)
                            .monospacedDigit()
                            .foregroundStyle(Palette.inkTertiary)
                            .help("Lines added and removed by this session")
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(height: 16)
            HStack(spacing: Space.s) {
                Button("Go to Session") { app.reveal(tab: tab.id, inProject: project.root) }
                    .buttonStyle(QuietButtonStyle())
                if isWorking {
                    Button("Interrupt") { tab.terminal?.send("\u{1B}") }
                        .buttonStyle(QuietButtonStyle())
                        .help("Presses Esc in the session, which stops the current turn")
                }
                if tab.isWaitingToResume || !tab.isRunning {
                    Button("Resume") {
                        project.sessions.resume(tab)
                        app.reveal(tab: tab.id, inProject: project.root)
                    }
                    .buttonStyle(QuietButtonStyle())
                }
                Spacer(minLength: 0)
                Button(tab.isRunning ? "End" : "Close") { project.sessions.close(tab) }
                    .buttonStyle(QuietButtonStyle())
            }
        }
        .padding(Space.m)
        .background(Palette.surface, in: .rect(cornerRadius: Radius.panel))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: Radius.panel, bottomLeadingRadius: Radius.panel)
                .fill(Palette.tag(app.tag(for: project.root).rawValue))
                .frame(width: 3)
        }
        .clipShape(.rect(cornerRadius: Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tab.title), \(statusText)")
    }
}

/// The status bar's sessions item: how many sessions run and how many wait, across all projects.
/// A click opens the Agents overview.
struct SessionsStatusItem: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let running = app.openProjects.reduce(0) { $0 + $1.sessions.runningClaudeCount }
        let waiting = app.openProjects.reduce(0) { $0 + $1.sessions.needsInputCount }
        Button {
            openWindow(id: WindowID.agents)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.grid.2x2")
                if waiting > 0 {
                    Text("\(waiting) waiting").foregroundStyle(Palette.needsInput)
                } else {
                    Text(running == 1 ? "1 session" : "\(running) sessions")
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Agents overview: every session in every open project (⌥⌘A)")
        .accessibilityLabel("Agents overview, \(running) running, \(waiting) waiting")
    }
}
