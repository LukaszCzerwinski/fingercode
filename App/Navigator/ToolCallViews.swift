import ClaudeBridge
import DesignSystem
import SwiftUI

/// A collapsible one-line row: the shape shared by tool calls and thinking.
struct DisclosureRow<Summary: View, Detail: View>: View {
    @Environment(ProjectModel.self) private var project
    let id: String
    let accessibilityLabel: String
    /// What a click on the row does instead of opening it in place; the chevron still opens it in place.
    var show: (() -> Void)?
    /// Whether what `show` shows is on screen.
    var isShown = false
    @ViewBuilder let summary: Summary
    @ViewBuilder let detail: Detail

    var body: some View {
        let isExpanded = project.navigator.isExpanded(id)
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let show {
                    HStack(spacing: 6) {
                        Button {
                            project.navigator.toggle(id)
                        } label: {
                            chevron(isExpanded).frame(minHeight: 20).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help(isExpanded ? "Hide the details" : "Show the details here")
                        .accessibilityLabel(isExpanded ? "Hide the details" : "Show the details here")
                        Button(action: show) {
                            HStack(spacing: 6) { summary }.frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel(accessibilityLabel)
                        .help("Show this change in the editor area")
                        .accessibilityHint("Shows the change in the editor area")
                        .accessibilityAddTraits(isShown ? .isSelected : [])
                    }
                } else {
                    Button {
                        project.navigator.toggle(id)
                    } label: {
                        HStack(spacing: 6) {
                            chevron(isExpanded)
                            summary
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityValue(isExpanded ? "expanded" : "collapsed")
                }
            }
            // Collapsed, a call is one line of the step's trace; it gets a frame only when opened.
            .padding(.horizontal, isExpanded || isShown ? Space.s : 0)
            .frame(minHeight: isExpanded ? 26 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isShown ? Palette.accent.opacity(0.16) : .clear, in: .rect(cornerRadius: Radius.control))
            if isExpanded {
                Rectangle().fill(Palette.line).frame(height: 1)
                detail.padding(Space.m)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(isExpanded ? Palette.line : .clear))
    }

    private func chevron(_ isExpanded: Bool) -> some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Palette.inkTertiary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .frame(width: 10)
    }
}

struct ThinkingRow: View {
    @Environment(\.searchHighlight) private var searchHighlight
    let id: String
    let text: String

    var body: some View {
        DisclosureRow(id: id, accessibilityLabel: "Thinking") {
            Text("Thinking")
                .font(.fcBody)
                .italic()
                .foregroundStyle(Palette.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } detail: {
            Text(AttributedString(text).highlighting(searchHighlight))
                .font(.fcBody)
                .lineSpacing(3)
                .foregroundStyle(Palette.inkSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ToolCallRow: View {
    @Environment(\.searchHighlight) private var searchHighlight
    @Environment(ProjectModel.self) private var project
    let call: ToolCall

    private var symbol: String {
        switch call.name {
        case "Read": "doc.text"
        case "Edit", "MultiEdit", "NotebookEdit": "pencil"
        case "Write": "square.and.pencil"
        case "Bash": "terminal"
        case "Grep", "Glob": "magnifyingglass"
        case "WebFetch", "WebSearch": "globe"
        case "Agent", "Task": "person.2"
        default: mcp == nil ? "wrench.and.screwdriver" : "puzzlepiece.extension"
        }
    }

    /// For a tool of an MCP server: the server and the tool, apart.
    private var mcp: (server: String, tool: String)? { MCPToolName.parse(call.name) }
    /// `mcp__server__tool` reads as "server › tool".
    private var title: String { mcp.map { "\($0.server) › \($0.tool)" } ?? call.name }

    /// Paths inside the project are shown from its root.
    private var shortTarget: String {
        let root = project.root.path + "/"
        return call.target.hasPrefix(root) ? String(call.target.dropFirst(root.count)) : call.target
    }

    private var outcome: (text: String, color: Color)? {
        switch call.result?.outcome {
        case .error: ("failed", Palette.error)
        case .denied: ("denied", Palette.needsInput)
        case .interrupted: ("interrupted", Palette.inkTertiary)
        case .success: nil
        case nil: ("no result", Palette.inkTertiary)
        }
    }

    /// An edit with its lines on record is shown in the editor area, where there is room to read it.
    private var showsInEditor: Bool { call.fileEdit?.hunks.isEmpty == false }

    /// What a click on the row does instead of opening it in place: an edit is shown in the editor area.
    private var showChange: (() -> Void)? {
        guard showsInEditor else { return nil }
        // Made on the click, not each time the list is drawn.
        let (call, changes, root) = (call, project.changes, project.root.path)
        return { changes.show(ChangesModel.Review(call: call, projectRoot: root)) }
    }

    var body: some View {
        DisclosureRow(
            id: call.id, accessibilityLabel: "\(title) \(shortTarget)", show: showChange,
            isShown: showsInEditor && project.changes.review?.callID == call.id
        ) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(Palette.inkSecondary)
                .frame(width: 16)
            Text(title).font(.fcHeading).foregroundStyle(Palette.ink).lineLimit(1).fixedSize()
            // The target takes whatever width is left and only then shortens, keeping both ends.
            Text(AttributedString(shortTarget).highlighting(searchHighlight))
                .font(.code(size: 12))
                .foregroundStyle(Palette.inkSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let edit = call.fileEdit {
                Text("+\(edit.addedLines)").font(.code(size: 11.5)).foregroundStyle(Palette.success).fixedSize()
                Text("−\(edit.removedLines)").font(.code(size: 11.5)).foregroundStyle(Palette.error).fixedSize()
            }
            if let outcome {
                Text(outcome.text).font(.fcCaption).foregroundStyle(outcome.color).fixedSize()
            }
        } detail: {
            VStack(alignment: .leading, spacing: Space.m) {
                if let edit = call.fileEdit {
                    FileEditView(edit: edit) { project.open(URL(fileURLWithPath: edit.path)) }
                } else if !call.input.isEmpty {
                    section("Input", call.input)
                }
                if let result = call.result, !result.text.isEmpty {
                    section(result.isTruncated ? "Result (shortened)" : "Result", result.text)
                }
                if call.subagentID != nil {
                    if project.navigator.subagentTranscript(of: call) != nil {
                        Button("Open the Agent's Conversation") { project.navigator.openSubagent(of: call) }
                            .buttonStyle(QuietButtonStyle())
                            .help("Read what the agent did, step by step")
                    } else {
                        Text("Claude Code no longer has this agent's conversation.")
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkTertiary)
                    }
                }
            }
        }
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.fcCaption).foregroundStyle(Palette.inkTertiary)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(AttributedString(text).highlighting(searchHighlight))
                    .font(.code(size: 12))
                    .lineSpacing(2)
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .lineLimit(400)
                    .fixedSize(horizontal: true, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The change a tool made to one file, as a compact unified diff.
private struct FileEditView: View {
    @Environment(\.searchHighlight) private var searchHighlight
    let edit: FileEdit
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text(edit.isNewFile ? "New file" : "Changes").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                Spacer()
                Button("Open file", action: open)
                    .buttonStyle(.plain)
                    .font(.fcCaption)
                    .foregroundStyle(Palette.accent)
                    .focusEffectDisabled()
            }
            if edit.hunks.isEmpty {
                Text("The transcript does not include the changed lines.")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
            }
            ForEach(Array(edit.hunks.enumerated()), id: \.offset) { _, hunk in
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        let lines = hunk.lines.prefix(ConversationSearch.shownHunkLines)
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(AttributedString(line.isEmpty ? " " : line).highlighting(searchHighlight))
                                .font(.code(size: 12))
                                .foregroundStyle(color(for: line))
                                .fixedSize(horizontal: true, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(tint(for: line))
                        }
                    }
                }
            }
        }
    }

    private func color(for line: String) -> Color {
        line.hasPrefix("+") ? Palette.success : (line.hasPrefix("-") ? Palette.error : Palette.inkSecondary)
    }

    private func tint(for line: String) -> Color {
        line.hasPrefix("+")
            ? Palette.success.opacity(0.1) : (line.hasPrefix("-") ? Palette.error.opacity(0.1) : .clear)
    }
}
