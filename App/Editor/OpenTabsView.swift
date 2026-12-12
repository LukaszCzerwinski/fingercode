import DesignSystem
import SwiftUI

/// The open tabs of the active group as a list, for when there are more of them than the strip shows:
/// type to narrow it down, pick with the arrow keys, close one, the ones that match, or all of them.
struct OpenTabsView: View {
    @Environment(ProjectModel.self) private var project
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var isFocused: Bool
    let dismiss: () -> Void

    private var group: EditorGroup { project.activeGroup }

    /// The tabs in the order of the strip; every word typed has to appear in the file's path.
    private var shown: [EditorTab] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return group.tabs }
        return group.tabs.filter { tab in
            let path = project.tree.relativePath(of: tab.document.url).lowercased()
            return words.allSatisfy { path.contains($0) }
        }
    }

    var body: some View {
        let tabs = shown
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Image(systemName: "rectangle.stack").foregroundStyle(Palette.inkTertiary)
                TextField("Open tabs", text: $query, prompt: Text("Filter the open tabs"))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($isFocused)
                    .onSubmit { show(tabs) }
                    .onKeyPress(.downArrow) { move(1, in: tabs) }
                    .onKeyPress(.upArrow) { move(-1, in: tabs) }
                    .onKeyPress(.delete, phases: .down) { press in
                        guard press.modifiers.contains(.command) else { return .ignored }
                        closeHighlighted(of: tabs)
                        return .handled
                    }
                    .onExitCommand(perform: dismiss)
            }
            .padding(.horizontal, Space.l)
            .frame(height: 44)

            Rectangle().fill(Palette.line).frame(height: 1)
            list(tabs)
            Rectangle().fill(Palette.line).frame(height: 1)
            footer(tabs)
        }
        .frame(width: 600)
        .background(Palette.surface, in: .rect(cornerRadius: Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
        .task {
            // The list opens on the tab being looked at.
            highlighted = group.tabs.firstIndex { $0.id == group.selectedID } ?? 0
            // Asked twice, as the other panels do: the first request can come before the field takes it.
            isFocused = true
            try? await Task.sleep(for: .milliseconds(80))
            isFocused = true
        }
        .onChange(of: query) { highlighted = 0 }
        .onChange(of: group.tabs.count) { _, count in
            // The last tab was closed from here: nothing is left to list.
            if count == 0 { dismiss() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open tabs")
    }

    @ViewBuilder
    private func list(_ tabs: [EditorTab]) -> some View {
        if tabs.isEmpty {
            Text(query.isEmpty ? "No file is open." : "No open tab matches “\(query)”.")
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.l)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tabs.enumerated()), id: \.element.id) { offset, tab in
                            OpenTabRow(
                                tab: tab, directory: directory(of: tab), isHighlighted: offset == highlighted,
                                isCurrent: tab.id == group.selectedID,
                                show: {
                                    highlighted = offset
                                    show(tabs)
                                },
                                close: { project.close(tab, in: group) }
                            )
                            .id(tab.id)
                        }
                    }
                    .padding(Space.xs)
                }
                .frame(maxHeight: 420)
                .onChange(of: highlighted, initial: true) { _, row in
                    if tabs.indices.contains(row) { proxy.scrollTo(tabs[row].id) }
                }
            }
        }
    }

    private func footer(_ tabs: [EditorTab]) -> some View {
        let unsaved = group.tabs.count { $0.document.isDirty }
        let isNarrowed = !query.isEmpty
        return HStack(spacing: Space.s) {
            Text(
                "\(group.tabs.count) open" + (unsaved == 0 ? "" : ", \(unsaved) unsaved")
                    + "     ↩ show     ⌘⌫ close"
            )
            .font(.fcCaption)
            .foregroundStyle(Palette.inkTertiary)
            .lineLimit(1)
            Spacer(minLength: Space.s)
            if isNarrowed {
                Button("Close \(tabs.count) Shown") {
                    project.close(tabs, in: group)
                    // Back to the whole list, to see what is left.
                    query = ""
                }
                .disabled(tabs.isEmpty)
                .help("Close the tabs that match what is typed")
            } else {
                Button("Close Others") { project.closeOtherTabs() }
                    .disabled(group.tabs.count < 2)
                    .help("Close every tab but the one being shown")
            }
            Button("Close All") { project.closeAllTabs() }
                .help("Close every tab of this group; unsaved files ask first")
        }
        .buttonStyle(CompactButtonStyle())
        .padding(.horizontal, Space.l)
        .frame(height: 38)
    }

    /// The folder of a tab's file inside the project, or its whole path for a file from elsewhere.
    private func directory(of tab: EditorTab) -> String {
        let path = project.tree.relativePath(of: tab.document.url)
        return ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
    }

    private func move(_ delta: Int, in tabs: [EditorTab]) -> KeyPress.Result {
        guard !tabs.isEmpty else { return .handled }
        highlighted = (highlighted + delta + tabs.count) % tabs.count
        return .handled
    }

    private func show(_ tabs: [EditorTab]) {
        guard tabs.indices.contains(highlighted) else { return }
        project.select(tabs[highlighted], in: group)
        dismiss()
    }

    /// Closes the highlighted tab and stays on the list, so several can be closed in a row.
    private func closeHighlighted(of tabs: [EditorTab]) {
        guard tabs.indices.contains(highlighted) else { return }
        project.close(tabs[highlighted], in: group)
        highlighted = min(highlighted, max(tabs.count - 2, 0))
    }
}

private struct OpenTabRow: View {
    let tab: EditorTab
    let directory: String
    let isHighlighted: Bool
    let isCurrent: Bool
    let show: () -> Void
    let close: () -> Void
    @State private var isHovered = false

    var body: some View {
        let document = tab.document
        HStack(spacing: Space.s) {
            Circle()
                .fill(document.isDirty ? Palette.ink : .clear)
                .frame(width: 6, height: 6)
            Text(document.name)
                .font(.fcBody)
                .italic(tab.isPreview)
                .strikethrough(document.isDeletedOnDisk)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Text(directory)
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
            if isCurrent {
                Text("shown")
                    .font(.code(size: 10))
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.raised, in: .capsule)
            }
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Palette.inkSecondary)
                    .frame(width: 18, height: 18)
                    .background(isHovered ? Palette.raised : .clear, in: .rect(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .opacity(isHovered || isHighlighted ? 1 : 0)
            .help("Close \(document.name)")
            .accessibilityLabel("Close \(document.name)")
        }
        .padding(.leading, Space.s)
        .padding(.trailing, Space.xs)
        .frame(height: 28)
        .background(
            isHighlighted ? Palette.accent.opacity(0.22) : (isHovered ? Palette.raised.opacity(0.6) : .clear),
            in: .rect(cornerRadius: Radius.control)
        )
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture(perform: show)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(document.name)\(document.isDirty ? ", unsaved changes" : "")\(isCurrent ? ", shown" : "")"
                + (directory.isEmpty ? "" : ", in \(directory)")
        )
        .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { show() }
        .accessibilityAction(named: "Close") { close() }
    }
}

/// At the end of the tab strip: how many files are open, and the way to the list of them.
struct OpenTabsButton: View {
    @Environment(ProjectModel.self) private var project
    let group: EditorGroup
    @State private var isHovered = false

    var body: some View {
        Button {
            project.activate(group)
            project.quickOpen = .tabs
        } label: {
            HStack(spacing: 4) {
                Text("\(group.tabs.count)").font(.code(size: 11)).monospacedDigit()
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(isHovered ? Palette.ink : Palette.inkSecondary)
            .padding(.horizontal, Space.s)
            .frame(height: 22)
            .background(isHovered ? Palette.raised : .clear, in: .rect(cornerRadius: Radius.control))
            .padding(.horizontal, 6)
            .frame(height: 34)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 1) }
        .help("List the open tabs, find one, or close them all")
        .accessibilityLabel("Open tabs, \(group.tabs.count)")
        .contextMenu {
            Button("Close Other Tabs") { project.close(group.tabs.filter { $0.id != group.selectedID }, in: group) }
            Button("Close All Tabs") { project.close(group.tabs, in: group) }
        }
    }
}
