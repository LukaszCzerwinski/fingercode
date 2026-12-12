import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// The MCP servers of this project's sessions: what Claude Code has, whether each one answers, which of
/// them sessions started here go without, and the CLI's own commands to add, remove and sign in. Also
/// where Claude in Chrome is chosen for new sessions.
struct MCPSheet: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var isAdding = false
    @State private var filter = ""

    private var mcp: MCPModel { project.mcp }
    private var off: Set<String> { app.mcpServersOff(in: project.root) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(Palette.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if let error = mcp.changeError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.fcCaption)
                            .foregroundStyle(Palette.error)
                    }
                    if isAdding { MCPAddForm { isAdding = false } }
                    serverGroups
                    if filter.isEmpty { browser }
                }
                .padding(Space.xl)
            }
            Rectangle().fill(Palette.line).frame(height: 1)
            footer
        }
        .frame(width: 700, height: 660)
        .background(Palette.canvas)
        .task { await mcp.refresh(in: project) }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MCP Servers").font(.fcTitle).foregroundStyle(Palette.ink)
                    Text("Tools for Claude Code sessions in \(project.root.lastPathComponent)")
                        .font(.fcBody)
                        .foregroundStyle(Palette.inkSecondary)
                }
                Spacer()
                Button {
                    Task { await mcp.refresh(in: project) }
                } label: {
                    Label("Check Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(QuietButtonStyle())
                .disabled(mcp.phase == .checking)
                .help("Asks `claude mcp list` again; the CLI starts each server for a moment")
            }
            HStack(spacing: Space.s) {
                summary
                Spacer(minLength: Space.m)
                TextField("Filter servers", text: $filter, prompt: Text("Filter"))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 170)
                    .accessibilityLabel("Filter servers")
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.xl)
        .padding(.bottom, Space.m)
    }

    @ViewBuilder private var summary: some View {
        switch mcp.phase {
        case .checking:
            ProgressView().controlSize(.small)
            Text("Asking Claude Code…").font(.fcCaption).foregroundStyle(Palette.inkSecondary)
        case .failed(let message):
            StatusDot(Palette.error)
            Text(message).font(.fcCaption).foregroundStyle(Palette.inkSecondary).lineLimit(2)
        case .idle:
            let used = mcp.servers.filter { !off.contains($0.name) }
            let connected = used.count { $0.status == .connected }
            let waiting = used.count { $0.status == .needsAuthentication }
            let failed = used.count { $0.status == .failed }
            let offCount = mcp.servers.count { off.contains($0.name) }
            MCPCount(connected, "connected", Palette.success)
            if waiting > 0 {
                MCPCount(waiting, waiting == 1 ? "needs signing in" : "need signing in", Palette.needsInput)
            }
            if failed > 0 { MCPCount(failed, failed == 1 ? "does not answer" : "do not answer", Palette.error) }
            if offCount > 0 { MCPCount(offCount, "off here", Palette.inkTertiary) }
            if let checkedAt = mcp.checkedAt {
                Text("checked \(checkedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
            }
        }
    }

    // MARK: Servers

    private func shown(_ servers: [MCPServer]) -> [MCPServer] {
        let typed = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !typed.isEmpty else { return servers }
        return servers.filter { $0.name.lowercased().contains(typed) || $0.target.lowercased().contains(typed) }
    }

    @ViewBuilder private var serverGroups: some View {
        let shared = shown(mcp.servers.filter { $0.origin == .configured && mcp.isShared($0) })
        let own = shown(mcp.servers.filter { $0.origin == .configured && !mcp.isShared($0) })
        let plugins = shown(mcp.servers.filter { if case .plugin = $0.origin { true } else { false } })
        let connectors = shown(mcp.servers.filter { $0.origin == .connector })
        // A server written in .mcp.json that the CLI does not list has not been approved or loaded yet.
        let unlisted = shown(
            mcp.projectEntries.filter { entry in !mcp.servers.contains { $0.name == entry.name } }.map {
                MCPServer(
                    name: $0.name, target: $0.target, transport: $0.transport,
                    status: mcp.phase == .checking ? .notChecked : .pendingApproval)
            })
        MCPGroup(title: "This project", note: ".mcp.json, shared with the team", servers: shared + unlisted)
        MCPGroup(title: "Yours", note: "added with claude mcp add", servers: own)
        MCPGroup(title: "From plugins", note: "each comes with its plugin", servers: plugins)
        MCPGroup(title: "Connectors", note: "from your claude.ai account", servers: connectors)
        if shared.isEmpty, unlisted.isEmpty, own.isEmpty, plugins.isEmpty, connectors.isEmpty, mcp.phase == .idle {
            Text(
                filter.isEmpty
                    ? "Claude Code has no MCP servers for this project yet." : "No server matches “\(filter)”."
            )
            .font(.fcBody)
            .foregroundStyle(Palette.inkSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Space.l)
        }
    }

    private var browser: some View {
        SettingsSection(title: "Browser") {
            SettingsRow(
                title: "Claude in Chrome",
                detail: "Lets new sessions here drive your Chrome through the Claude extension "
                    + "(--chrome). Running sessions keep what they started with."
            ) {
                Picker("Claude in Chrome", selection: chrome) {
                    Text("As in Claude Code").tag(Bool?.none)
                    Text("On").tag(Bool?.some(true))
                    Text("Off").tag(Bool?.some(false))
                }
                .labelsHidden()
                .frame(width: 190)
            }
        }
    }

    private var chrome: Binding<Bool?> {
        Binding {
            project.settings.sessionChrome
        } set: { value in
            project.settings.sessionChrome = value
            project.saveSettings()
        }
    }

    private var footer: some View {
        HStack(spacing: Space.m) {
            Button(isAdding ? "Cancel Adding" : "Add a Server…") { isAdding.toggle() }
                .buttonStyle(QuietButtonStyle())
            Text(
                "A switch turned off withholds that server's tools from sessions FingerCode starts in this "
                    + "project. Claude Code's own settings stay as they are; running sessions keep what they have."
            )
            .font(.fcCaption)
            .foregroundStyle(Palette.inkTertiary)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.s)
            Button("Done") { dismiss() }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
        .padding(Space.l)
    }
}

/// The form behind "Add a Server…": what `claude mcp add` needs, and where the CLI should write it.
private struct MCPAddForm: View {
    @Environment(ProjectModel.self) private var project
    let close: () -> Void
    @State private var name = ""
    @State private var transport = MCPServerDraft.Transport.stdio
    @State private var line = ""
    @State private var variables = ""
    @State private var scope = MCPServer.Scope.project
    @State private var isWorking = false

    private var draft: MCPServerDraft {
        let words = transport == .stdio ? MCPServer.splitCommandLine(line) : [line.trimmingCharacters(in: .whitespaces)]
        var pairs: [String: String] = [:]
        for row in variables.split(whereSeparator: \.isNewline) {
            let separator: Character = transport == .stdio ? "=" : ":"
            guard let cut = row.firstIndex(of: separator) else { continue }
            let key = row[..<cut].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { pairs[key] = row[row.index(after: cut)...].trimmingCharacters(in: .whitespaces) }
        }
        return MCPServerDraft(
            name: name.trimmingCharacters(in: .whitespaces), transport: transport, commandOrURL: words.first ?? "",
            arguments: Array(words.dropFirst()), environment: transport == .stdio ? pairs : [:],
            headers: transport == .stdio ? [:] : pairs, scope: scope)
    }

    private var scopeNote: String {
        switch scope {
        case .project: "Written to .mcp.json in the project, for everyone who works on it."
        case .local: "Kept in your Claude Code settings, for you in this project only."
        case .user: "Kept in your Claude Code settings (~/.claude.json), for you in every project."
        }
    }

    var body: some View {
        SettingsSection(title: "Add a server") {
            SettingsRow(title: "Name", detail: "Letters, digits, - and _.") {
                TextField("Name", text: $name, prompt: Text("docs"))
                    .accessibilityLabel("Server name")
                    .frame(width: 300)
            }
            SettingsRow(title: "Kind", detail: "A program on this Mac, or a server on the web.") {
                Picker("Kind", selection: $transport) {
                    Text("Program (stdio)").tag(MCPServerDraft.Transport.stdio)
                    Text("Web (HTTP)").tag(MCPServerDraft.Transport.http)
                    Text("Web (SSE)").tag(MCPServerDraft.Transport.sse)
                }
                .labelsHidden()
                .frame(width: 300)
            }
            SettingsRow(
                title: transport == .stdio ? "Command" : "URL",
                detail: transport == .stdio ? "As you would type it in a terminal." : "Where the server answers."
            ) {
                TextField(
                    "Command or URL", text: $line,
                    prompt: Text(transport == .stdio ? "npx -y @scope/server" : "https://example.com/mcp")
                )
                .accessibilityLabel(transport == .stdio ? "Command" : "Server URL")
                .font(.fcCode)
                .frame(width: 300)
            }
            SettingsRow(
                title: transport == .stdio ? "Environment" : "Headers",
                detail: transport == .stdio
                    ? "One KEY=value per line. Stored by Claude Code, not by FingerCode."
                    : "One Name: value per line. Stored by Claude Code, not by FingerCode."
            ) {
                TextEditor(text: $variables)
                    .accessibilityLabel(transport == .stdio ? "Environment variables" : "Headers")
                    .font(.fcCode)
                    .frame(width: 300, height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.line))
            }
            SettingsRow(title: "For", detail: scopeNote) {
                Picker("For", selection: $scope) {
                    Text("This project, shared").tag(MCPServer.Scope.project)
                    Text("Only you, this project").tag(MCPServer.Scope.local)
                    Text("Only you, every project").tag(MCPServer.Scope.user)
                }
                .labelsHidden()
                .frame(width: 300)
            }
            HStack(spacing: Space.s) {
                if let problem = draft.problem, !name.isEmpty || !line.isEmpty {
                    Text(problem).font(.fcCaption).foregroundStyle(Palette.needsInput)
                }
                Spacer()
                if isWorking { ProgressView().controlSize(.small) }
                Button("Add with `claude mcp add`") {
                    isWorking = true
                    let draft = draft
                    Task {
                        if await project.mcp.add(draft, in: project) { close() }
                        isWorking = false
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(draft.problem != nil || isWorking)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
        }
        .textFieldStyle(.roundedBorder)
    }
}
