import DesignSystem
import SearchKit
import SwiftUI

/// ⌘P: type part of a path, optionally `:line`, and press Return.
struct QuickOpenView: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var results: [QuickOpenResult] = []
    @State private var linkedResults: [LinkedFile] = []
    @State private var highlighted = 0
    @FocusState private var isFocused: Bool
    let mode: ProjectModel.QuickOpenMode
    let dismiss: () -> Void

    init(mode: ProjectModel.QuickOpenMode, dismiss: @escaping () -> Void) {
        self.mode = mode
        self.dismiss = dismiss
    }

    /// In line mode the field holds just `42` or `42:7`; in file mode a leading `:` means the same thing.
    private var parsed: QuickOpenQuery { QuickOpenQuery(mode == .line ? ":" + query : query) }
    private var goesToLineInCurrentFile: Bool { mode == .line || query.hasPrefix(":") }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Image(systemName: mode == .line ? "arrow.right.to.line" : "magnifyingglass")
                    .foregroundStyle(Palette.inkTertiary)
                TextField(
                    mode == .line ? "Go to line" : "Go to file", text: $query,
                    prompt: Text(mode == .line ? "Line number, or line:column" : "File name, or name:line")
                )
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($isFocused)
                .onSubmit(openHighlighted)
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onExitCommand(perform: dismiss)
            }
            .padding(.horizontal, Space.l)
            .frame(height: 44)

            Rectangle().fill(Palette.line).frame(height: 1)
            resultList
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
        // Re-run when the index lands, so a query typed during indexing still gets its results.
        .task(id: [query, String(project.indexedFileCount ?? -1)]) {
            guard !goesToLineInCurrentFile else { return }
            let text = parsed.text
            let found = await project.index.search(text, recents: project.recentFiles, limit: 60)
            guard !Task.isCancelled else { return }
            results = found
            highlighted = 0
            // Then the rest of the workspace: files of the linked folders, after the project's own.
            let folders = app.linkedFolders(of: project.root)
            let git = app.environment != nil ? app.git : nil
            let others = await project.linked.search(text, in: folders, git: git, limit: 12)
            guard !Task.isCancelled else { return }
            linkedResults = others
        }
    }

    @ViewBuilder private var resultList: some View {
        if goesToLineInCurrentFile {
            hint(lineHint)
        } else if results.isEmpty && linkedResults.isEmpty {
            hint(emptyMessage)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(results.enumerated()), id: \.offset) { offset, result in
                            QuickOpenRow(result: result, isHighlighted: offset == highlighted)
                                .id(offset)
                                .onTapGesture {
                                    highlighted = offset
                                    openHighlighted()
                                }
                        }
                        ForEach(Array(linkedResults.enumerated()), id: \.offset) { offset, file in
                            let row = results.count + offset
                            QuickOpenRow(
                                result: file.result, isHighlighted: row == highlighted,
                                folder: file.folder.lastPathComponent
                            )
                            .id(row)
                            .onTapGesture {
                                highlighted = row
                                openHighlighted()
                            }
                        }
                    }
                    .padding(Space.xs)
                }
                .frame(maxHeight: 340)
                .onChange(of: highlighted) { _, row in proxy.scrollTo(row) }
            }
        }
    }

    private var lineHint: String {
        guard let document = project.activeDocument, document.content == .text else {
            return "Open a text file first to jump to a line."
        }
        guard let line = parsed.line else { return "Type a line number from 1 to \(document.lineCount.formatted())." }
        return "Press Return to go to line \(line.formatted()) in \(document.name)."
    }

    private var emptyMessage: String {
        if project.indexedFileCount == nil { return "Indexing files…" }
        return parsed.text.isEmpty ? "Files you open will be listed here." : "No file matches “\(parsed.text)”."
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.fcBody)
            .foregroundStyle(Palette.inkSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.l)
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        let count = results.count + linkedResults.count
        guard count > 0 else { return .handled }
        highlighted = (highlighted + delta + count) % count
        return .handled
    }

    private func openHighlighted() {
        if goesToLineInCurrentFile {
            if let document = project.activeDocument, let line = parsed.line {
                document.jump(toLine: line, column: parsed.column ?? 1)
                dismiss()
            }
            return
        }
        if results.indices.contains(highlighted) {
            let url = project.root.appendingPathComponent(results[highlighted].path)
            project.open(url, line: parsed.line, column: parsed.column)
        } else if linkedResults.indices.contains(highlighted - results.count) {
            project.open(linkedResults[highlighted - results.count].url, line: parsed.line, column: parsed.column)
        } else {
            return
        }
        dismiss()
    }
}

private struct QuickOpenRow: View {
    let result: QuickOpenResult
    let isHighlighted: Bool
    /// For a file of a linked folder: the folder's name.
    var folder: String?

    var body: some View {
        let path = result.path
        let nameStart = path.utf8.count - (path as NSString).lastPathComponent.utf8.count
        let directory = (path as NSString).deletingLastPathComponent
        HStack(spacing: Space.s) {
            highlightedName(path: path, nameStart: nameStart)
                .font(.fcBody)
                .lineLimit(1)
            Text(directory)
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
            if let folder {
                Text(folder)
                    .font(.code(size: 10))
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.raised, in: .capsule)
                    .accessibilityLabel("in \(folder)")
            }
        }
        .padding(.horizontal, Space.m)
        .frame(height: 28)
        .background(isHighlighted ? Palette.accent.opacity(0.22) : .clear, in: .rect(cornerRadius: Radius.control))
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(path)
        .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : .isButton)
    }

    /// The file name with matched characters emphasised.
    private func highlightedName(path: String, nameStart: Int) -> Text {
        let matched = Set(result.match.positions)
        var text = Text("")
        var offset = nameStart
        for character in (path as NSString).lastPathComponent {
            let piece = Text(String(character))
            let styled =
                matched.contains(offset)
                ? piece.foregroundStyle(Palette.accent).fontWeight(.semibold)
                : piece.foregroundStyle(Palette.ink)
            // swiftlint:disable:next shorthand_operator
            text = text + styled
            offset += String(character).utf8.count
        }
        return text
    }
}

extension ProjectModel {
    /// The panels that come up over the window's top: files, a line, commands, projects, the open tabs.
    enum QuickOpenMode { case file, line, commands, projects, tabs }
}
