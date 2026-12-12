import AppKit
import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// One figure of the summary: a dot, a number and what it counts.
struct MCPCount: View {
    let count: Int
    let label: String
    let color: Color

    init(_ count: Int, _ label: String, _ color: Color) {
        self.count = count
        self.label = label
        self.color = color
    }

    var body: some View {
        HStack(spacing: 5) {
            StatusDot(color)
            Text("\(count)").font(.fcCaption.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.ink)
            Text(label).font(.fcCaption).foregroundStyle(Palette.inkSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Palette.raised, in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

/// A group of servers as one card: where they come from, how many are in use, and one switch for all.
struct MCPGroup: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    let title: String
    let note: String
    let servers: [MCPServer]

    var body: some View {
        if !servers.isEmpty {
            let off = app.mcpServersOff(in: project.root)
            let inUse = servers.count { !off.contains($0.name) }
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text(title.uppercased())
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .tracking(1.2)
                        .foregroundStyle(Palette.inkSecondary)
                        .accessibilityAddTraits(.isHeader)
                    Text(note).font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                    Spacer()
                    Text("\(inUse) of \(servers.count) on")
                        .font(.fcCaption)
                        .monospacedDigit()
                        .foregroundStyle(Palette.inkTertiary)
                    if servers.count > 1 {
                        Button(inUse == 0 ? "All On" : "All Off") {
                            for server in servers { app.setMCPServer(server.name, off: inUse != 0, in: project.root) }
                        }
                        .buttonStyle(.plain)
                        .font(.fcCaption)
                        .foregroundStyle(Palette.accent)
                        .accessibilityLabel("\(inUse == 0 ? "Turn on" : "Turn off") all in \(title)")
                    }
                }
                .padding(.horizontal, 2)
                VStack(spacing: 0) {
                    ForEach(Array(servers.enumerated()), id: \.element.id) { index, server in
                        if index > 0 { Rectangle().fill(Palette.line).frame(height: 1).padding(.leading, 34) }
                        MCPServerRow(server: server, isOff: off.contains(server.name))
                    }
                }
                .background(Palette.surface, in: .rect(cornerRadius: Radius.panel))
                .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line))
            }
        }
    }
}

private struct MCPServerRow: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    let server: MCPServer
    let isOff: Bool

    private var state: (text: String, color: Color) {
        if isOff { return ("Off in sessions here", Palette.inkTertiary) }
        return switch server.status {
        case .connected: ("Connected", Palette.success)
        case .needsAuthentication: ("Needs signing in", Palette.needsInput)
        case .failed: ("Does not answer", Palette.error)
        case .pendingApproval: ("Waiting for your approval in a session", Palette.warning)
        case .notChecked: ("Not checked", Palette.inkTertiary)
        case .unknown(let text): (text, Palette.inkSecondary)
        }
    }

    /// `plugin:name:server` reads as the server, with its plugin beside it.
    private var title: String {
        switch server.origin {
        case .plugin(let plugin):
            let own = server.name.split(separator: ":").last.map(String.init) ?? server.name
            return own == plugin ? own : "\(own)  (\(plugin))"
        case .connector: return String(server.name.dropFirst("claude.ai ".count))
        case .configured: return server.name
        }
    }

    var body: some View {
        HStack(spacing: Space.m) {
            StatusDot(state.color).frame(width: 10)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.s) {
                    Text(title)
                        .font(.fcHeading)
                        .foregroundStyle(isOff ? Palette.inkSecondary : Palette.ink)
                        .lineLimit(1)
                    if let transport = server.transport {
                        Text(transport.rawValue)
                            .font(.code(size: 10))
                            .foregroundStyle(Palette.inkSecondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Palette.raised, in: .capsule)
                    }
                }
                Text(server.target)
                    .font(.code(size: 11))
                    .foregroundStyle(Palette.inkTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: Space.m)
            Text(state.text).font(.fcCaption).foregroundStyle(state.color).lineLimit(1).fixedSize()
            if server.status == .needsAuthentication, !isOff {
                Button("Sign In") { project.mcp.signIn(to: server, in: project) }
                    .buttonStyle(QuietButtonStyle())
                    .controlSize(.small)
                    .help("Runs `claude mcp login` in a terminal tab")
                    .accessibilityLabel("Sign in to \(title)")
            }
            Toggle(
                "Use \(title) in sessions here",
                isOn: Binding {
                    !isOff
                } set: { isOn in
                    app.setMCPServer(server.name, off: !isOn, in: project.root)
                }
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(isOff ? "Off: sessions started here do not get its tools" : "On: sessions started here may use it")
            Menu {
                if server.origin == .configured {
                    if project.mcp.isShared(server) {
                        Button("Remove from .mcp.json (for Everyone on the Project)") { remove(.project) }
                    } else {
                        Button("Remove: Yours, in This Project") { remove(.local) }
                        Button("Remove: Yours, in Every Project") { remove(.user) }
                    }
                    Divider()
                }
                Button("Copy Name") { copy(server.name) }
                Button("Copy Tool Rule") { copy(MCPToolName.rule(forServer: server.name)) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 18, height: 18).contentShape(.rect)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More for \(title)")
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 9)
        .opacity(isOff ? 0.75 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title), \(state.text)")
    }

    private func remove(_ scope: MCPServer.Scope) {
        Task { await project.mcp.remove(server, scope: scope, in: project) }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
