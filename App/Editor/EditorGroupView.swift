import ClaudeBridge
import DesignSystem
import EditorKit
import SwiftUI
import UniformTypeIdentifiers

/// One editor group: its tab strip and the selected document.
struct EditorGroupView: View {
    @Environment(ProjectModel.self) private var project
    let group: EditorGroup

    private var isActive: Bool { project.activeGroupID == group.id }

    var body: some View {
        VStack(spacing: 0) {
            TabStrip(group: group, isActive: isActive)
            Rectangle().fill(Palette.line).frame(height: 1)
            if let document = group.selected {
                // One view for every document: the editor inside it stays and takes the next file's text.
                DocumentView(document: document, group: group)
            } else {
                Rectangle().fill(Palette.canvas)
            }
        }
        .background(Palette.canvas, ignoresSafeAreaEdges: [])
        .simultaneousGesture(TapGesture().onEnded { project.activate(group) })
    }
}

/// Identifies a dragged tab: which group it came from and which document it shows.
struct TabDragPayload: Codable, Transferable {
    let group: UUID
    let tab: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .fingerCodeTab)
    }
}

extension UTType {
    static let fingerCodeTab = UTType(exportedAs: "dev.onefinger.fingercode.tab")
}

private struct TabStrip: View {
    @Environment(ProjectModel.self) private var project
    let group: EditorGroup
    let isActive: Bool

    var body: some View {
        // Worked out once for the strip, not once for each tab.
        let agentFiles = project.sessions.agentFiles
        HStack(spacing: 0) {
            tabs(agentFiles)
            if group.tabs.count > 1 { OpenTabsButton(group: group) }
        }
        .frame(height: 34)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .dropDestination(for: TabDragPayload.self) { payloads, _ in
            guard let payload = payloads.first else { return false }
            project.moveTab(payload.tab, from: payload.group, to: group, at: nil)
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open files")
    }

    private func tabs(_ agentFiles: AgentFiles) -> some View {
        ScrollViewReader { strip in
            ScrollView(.horizontal, showsIndicators: false) {
                // Lazy: only the tabs in view exist, so the strip costs the same with five files open
                // as with sixty. Each tab is given only what is its own, so a change of selection works
                // out two tabs again and not all of those.
                LazyHStack(spacing: 0) {
                    ForEach(Array(group.tabs.enumerated()), id: \.element.id) { index, tab in
                        TabItem(
                            tab: tab, group: group, index: index, isSelected: tab.id == group.selectedID,
                            isGroupActive: isActive,
                            agentWork: agentFiles.isEmpty ? nil : agentFiles.kind(ofPath: tab.document.url.path))
                    }
                }
            }
            // With more tabs than fit, the one just opened or picked comes into view.
            .onChange(of: group.selectedID, initial: true) { _, selected in
                if let selected { strip.scrollTo(selected) }
            }
        }
    }
}

private struct TabItem: View {
    @Environment(ProjectModel.self) private var project
    let tab: EditorTab
    let group: EditorGroup
    let index: Int
    let isSelected: Bool
    let isGroupActive: Bool
    let agentWork: AgentFileActivity.Kind?
    @State private var isHovered = false

    private var document: EditorDocument { tab.document }

    var body: some View {
        HStack(spacing: 6) {
            if let agentWork {
                AgentWorkMark(agentWork == .writing ? Palette.working : Palette.inkSecondary)
                    .transition(.opacity)
            }
            Text(document.name)
                .font(.fcBody)
                .italic(tab.isPreview)
                .strikethrough(document.isDeletedOnDisk)
                .foregroundStyle(isSelected ? Palette.ink : Palette.inkSecondary)
                .lineLimit(1)
            closeControl
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.s)
        .frame(height: 34)
        .animation(.easeOut(duration: 0.25), value: agentWork)
        // Never let a tab's fill extend up under the title bar.
        .background(
            isSelected ? Palette.canvas : (isHovered ? Palette.raised.opacity(0.6) : .clear), ignoresSafeAreaEdges: []
        )
        .overlay(alignment: .top) {
            // The selected tab in the focused group carries the accent line.
            Rectangle()
                .fill(isSelected ? (isGroupActive ? Palette.accent : Palette.inkTertiary) : .clear)
                .frame(height: 2)
        }
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.line).frame(width: 1) }
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { project.pin(document) }
        .onTapGesture { project.select(tab, in: group) }
        .draggable(TabDragPayload(group: group.id, tab: tab.id))
        .dropDestination(for: TabDragPayload.self) { payloads, _ in
            guard let payload = payloads.first else { return false }
            project.moveTab(payload.tab, from: payload.group, to: group, at: index)
            return true
        }
        .contextMenu {
            Button("Close") { project.close(tab, in: group) }
            Button("Close others") { project.close(group.tabs.filter { $0.id != tab.id }, in: group) }
            Button("Close to the right") { project.closeTabs(after: tab, in: group) }
            Button("Close all") { project.close(group.tabs, in: group) }
            Divider()
            Button("Show in file tree") { project.tree.reveal(document.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([document.url]) }
            Button("Copy path") { Pasteboard.copy(document.url.path) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(document.name)\(document.isDirty ? ", unsaved changes" : "")\(tab.isPreview ? ", preview" : "")"
                + (agentWork == nil ? "" : ", an agent is working on it")
        )
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { project.select(tab, in: group) }
        .accessibilityAction(named: "Close") { project.close(tab, in: group) }
        .help(document.url.path.abbreviatingHome)
    }

    /// A dot while there are unsaved changes; a close button on hover or when selected.
    private var closeControl: some View {
        Button {
            project.close(tab, in: group)
        } label: {
            ZStack {
                if document.isDirty && !isHovered {
                    Circle().fill(Palette.ink).frame(width: 7, height: 7)
                } else {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Palette.inkSecondary)
                        .opacity(isHovered || isSelected ? 1 : 0)
                }
            }
            .frame(width: 18, height: 18)
            .background(isHovered ? Palette.raised : .clear, in: .rect(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }
}

/// The body of a tab: banners for anything needing a decision, then the content for the file's kind.
private struct DocumentView: View {
    @Environment(ProjectModel.self) private var project
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(Preferences.editorFontSizeKey) private var editorFontSize = Preferences.defaultEditorFontSize
    @AppStorage(Preferences.editorLigaturesKey) private var editorLigatures = false
    let document: EditorDocument
    let group: EditorGroup
    @State private var comparing: TextFile?

    var body: some View {
        VStack(spacing: 0) {
            if let disk = document.conflict {
                Banner(
                    icon: "exclamationmark.triangle.fill", tint: Palette.needsInput,
                    message: "This file changed on disk while you have unsaved edits."
                ) {
                    Button("Compare") { comparing = disk }
                    Button("Keep mine") { document.keepMine() }
                    Button("Load from disk") { document.loadFromDisk() }
                }
            } else if document.isDeletedOnDisk {
                Banner(
                    icon: "trash", tint: Palette.inkSecondary,
                    message: "This file was deleted or moved outside FingerCode. Saving will create it again."
                ) { EmptyView() }
            }
            if let error = document.saveError {
                Banner(icon: "xmark.octagon.fill", tint: Palette.error, message: "Could not save: \(error)") {
                    Button("Dismiss") { document.dismissSaveError() }
                }
            }
            if document.isLimited {
                Banner(
                    icon: "bolt.slash", tint: Palette.inkSecondary,
                    message: "Large file (\(document.lineCount.formatted()) lines): "
                        + "syntax highlighting is off to keep editing fast."
                ) { EmptyView() }
            }
            content
        }
        .sheet(item: $comparing) { disk in ConflictCompareSheet(document: document, disk: disk) }
        .onChange(of: document.id) { comparing = nil }
    }

    @ViewBuilder private var content: some View {
        switch document.content {
        case .loading:
            Rectangle().fill(Palette.canvas)
        case .text:
            VStack(spacing: 0) {
                if document.hasPreview {
                    HStack {
                        PreviewModeSwitch(document: document)
                        Spacer()
                    }
                    .padding(.horizontal, Space.m)
                    .frame(height: 34)
                    .background(Palette.surface)
                    .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
                }
                if PackageScriptsBar.applies(to: document) { PackageScriptsBar(document: document) }
                if document.hasPreview, document.showsPreview {
                    if document.language.id == "svg" {
                        SVGPreview(document: document).id(document.id)
                    } else {
                        MarkdownPreview(document: document).id(document.id)
                    }
                } else {
                    CodeEditor(
                        document: document, contentVersion: document.contentVersion, jump: document.pendingJump,
                        completions: document.pendingCompletions,
                        wantsFocus: document.wantsFocus, lineChanges: document.lineChanges,
                        problems: project.languages.problems(in: document.url),
                        theme: EditorTheme(
                            variant: colorScheme == .dark ? .dark : .light, fontSize: editorFontSize,
                            ligatures: editorLigatures),
                        onEdit: { project.pin(document) }, onFocus: { project.activate(group) },
                        onSelection: { project.selectionChanged(in: document) },
                        onCompletionWanted: { project.completeWhileTyping(in: document) },
                        onCompletionAsked: { project.complete() })
                    if let info = document.symbolInfo { SymbolInfoStrip(text: info) { document.symbolInfo = nil } }
                }
            }
        case .image:
            ImagePreview(url: document.url)
        case .media(let kind):
            MediaPreview(url: document.url, kind: kind).id(document.id)
        case .binary(let size):
            Notice(
                title: "\(document.name) is a binary file",
                detail: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
                    + ". FingerCode shows text, pictures, films and sounds."
            ) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([document.url]) }
            }
        case .unreadable(let reason):
            Notice(title: "\(document.name) could not be opened", detail: reason) { EmptyView() }
        }
    }
}

extension TextFile: @retroactive Identifiable {
    public var id: Date { fingerprint.modified }
}

private struct Banner<Actions: View>: View {
    let icon: String
    let tint: Color
    let message: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(message).font(.fcBody).foregroundStyle(Palette.ink)
            Spacer(minLength: Space.m)
            actions.controlSize(.small)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 6)
        .background(Palette.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

private struct Notice<Actions: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title).font(.fcHeading).foregroundStyle(Palette.ink)
            Text(detail).font(.fcBody).foregroundStyle(Palette.inkSecondary).textSelection(.enabled)
            actions.padding(.top, Space.xs)
        }
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.canvas)
    }
}

private struct ImagePreview: View {
    let url: URL

    var body: some View {
        Group {
            if let image = NSImage(contentsOf: url) {
                VStack(spacing: Space.m) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                        .accessibilityLabel("Preview of \(url.lastPathComponent)")
                    Text("\(Int(image.size.width)) × \(Int(image.size.height))")
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkSecondary)
                }
                .padding(Space.xl)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Notice(
                    title: "\(url.lastPathComponent) could not be previewed", detail: "The image data is not readable."
                ) {
                    EmptyView()
                }
            }
        }
        .background(Palette.canvas)
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// What the language server says about a symbol, docked under the editor until the cursor moves.
private struct SymbolInfoStrip: View {
    let text: String
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Palette.line).frame(height: 1)
            HStack(alignment: .top, spacing: Space.m) {
                ScrollView {
                    MarkdownView(text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Space.m)
                }
                .frame(maxHeight: 180)
                .fixedSize(horizontal: false, vertical: true)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.inkSecondary)
                .padding(.top, Space.m)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close symbol info")
            }
            .padding(.horizontal, Space.l)
        }
        .background(Palette.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Symbol info")
    }
}
