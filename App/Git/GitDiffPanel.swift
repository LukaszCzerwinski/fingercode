import DesignSystem
import EditorKit
import GitKit
import SwiftUI

/// A file's diff, shown over the editor area: one block per hunk, each with its own stage, unstage or
/// discard action.
struct GitDiffPanel: View {
    @Environment(ProjectModel.self) private var project
    let shown: ChangesModel.Shown
    @State private var pendingDiscard: PendingDiscard?
    /// Changed lines picked in each hunk (by the hunk's position), to stage, unstage or discard alone.
    @State private var picked: [Int: IndexSet] = [:]

    private struct PendingDiscard {
        let hunk: GitDiff.Hunk
        let lines: IndexSet?
    }
    @AppStorage(DiffLayout.storageKey) private var layout = DiffLayout.unified
    @State private var viewportWidth: CGFloat = 800

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Palette.line).frame(height: 1)
            if let note = shown.note {
                Text(note)
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(Space.xl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let file = shown.file {
                GeometryReader { geometry in
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: Space.m) {
                            ForEach(Array(file.hunks.enumerated()), id: \.offset) { index, hunk in
                                hunkView(hunk, at: index)
                            }
                        }
                        .padding(.vertical, Space.s)
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
                    }
                    .onChange(of: geometry.size.width, initial: true) { _, width in viewportWidth = width }
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Diff of \(shown.path)")
        // A new diff has other lines: what was picked no longer points at anything.
        .onChange(of: shown.file) { picked = [:] }
        .confirmationDialog(
            pendingDiscard?.lines == nil ? "Discard this hunk?" : "Discard the picked lines?",
            isPresented: .init(get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } }),
            presenting: pendingDiscard
        ) { pending in
            Button("Discard", role: .destructive) {
                Task { await project.changes.apply(.discard, to: pending.hunk, lines: pending.lines, in: project) }
            }
        } message: { _ in
            Text("The lines go back to what is staged or committed. This cannot be undone.")
        }
    }

    private var header: some View {
        HStack(spacing: Space.s) {
            Text(shown.path).font(.fcCode).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
            Text(shown.isUntracked ? "untracked" : (shown.isStaged ? "staged" : "not staged"))
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Palette.raised, in: .capsule)
            Spacer()
            DiffLayoutSwitch()
            Button("Open File") {
                project.changes.closeDiff()
                project.open(project.changesRoot.appendingPathComponent(shown.path))
            }
            .buttonStyle(QuietButtonStyle())
            Button("Close Diff") { project.changes.closeDiff() }
                .buttonStyle(QuietButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, Space.m)
        .frame(height: 40)
        .background(Palette.surface)
    }

    private func hunkView(_ hunk: GitDiff.Hunk, at index: Int) -> some View {
        let lines = picked[index].flatMap { $0.isEmpty ? nil : $0 }
        let what = lines.map { $0.count == 1 ? "1 Line" : "\($0.count) Lines" } ?? "Hunk"
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s) {
                Text(hunk.header).font(.code(size: 11)).foregroundStyle(Palette.inkTertiary).lineLimit(1)
                Spacer(minLength: Space.l)
                if !shown.isUntracked {
                    if lines != nil { Button("Clear") { picked[index] = nil } }
                    if shown.isStaged {
                        Button("Unstage \(what)") {
                            Task { await project.changes.apply(.unstage, to: hunk, lines: lines, in: project) }
                        }
                    } else {
                        Button("Discard \(what)…") { pendingDiscard = PendingDiscard(hunk: hunk, lines: lines) }
                        Button("Stage \(what)") {
                            Task { await project.changes.apply(.stage, to: hunk, lines: lines, in: project) }
                        }
                    }
                }
            }
            .buttonStyle(QuietButtonStyle())
            .controlSize(.small)
            .padding(.horizontal, Space.m)
            .padding(.vertical, 4)
            .background(Palette.surface)
            if layout == .split {
                SideBySideRows(lines: Self.diffLines(hunk), viewportWidth: viewportWidth)
            } else {
                ForEach(Array(Self.numbered(hunk).enumerated()), id: \.offset) { offset, line in
                    let canPick = !shown.isUntracked && (line.kind == .added || line.kind == .removed)
                    GitDiffLineRow(
                        line: line, isPicked: picked[index]?.contains(offset) == true,
                        toggle: canPick ? { toggle(offset, in: index) } : nil)
                }
            }
        }
    }

    private func toggle(_ line: Int, in hunk: Int) {
        var lines = picked[hunk] ?? IndexSet()
        if lines.contains(line) { lines.remove(line) } else { lines.insert(line) }
        picked[hunk] = lines.isEmpty ? nil : lines
    }

    /// The hunk's lines for the two-column layout. The "no newline at end of file" note has no column.
    static func diffLines(_ hunk: GitDiff.Hunk) -> [DiffLine] {
        numbered(hunk).enumerated().compactMap { index, line in
            let kind: DiffLine.Kind? =
                switch line.kind {
                case .context: .context
                case .added: .added
                case .removed: .removed
                case .noNewline: nil
                }
            return kind.map {
                DiffLine(id: index, kind: $0, text: line.text, oldNumber: line.old, newNumber: line.new)
            }
        }
    }

    struct NumberedLine {
        let kind: GitDiff.Line.Kind
        let text: String
        let old: Int?
        let new: Int?
    }

    /// The hunk's lines with their line numbers on each side.
    static func numbered(_ hunk: GitDiff.Hunk) -> [NumberedLine] {
        var old = hunk.oldStart
        var new = hunk.newStart
        return hunk.lines.map { line in
            switch line.kind {
            case .context:
                defer {
                    old += 1
                    new += 1
                }
                return NumberedLine(kind: .context, text: line.text, old: old, new: new)
            case .added:
                defer { new += 1 }
                return NumberedLine(kind: .added, text: line.text, old: nil, new: new)
            case .removed:
                defer { old += 1 }
                return NumberedLine(kind: .removed, text: line.text, old: old, new: nil)
            case .noNewline:
                return NumberedLine(kind: .noNewline, text: "No newline at end of file", old: nil, new: nil)
            }
        }
    }
}

struct GitDiffLineRow: View {
    let line: GitDiffPanel.NumberedLine
    /// Whether the line is picked to be staged, unstaged or discarded on its own.
    var isPicked = false
    /// Picks or unpicks the line; nil where lines cannot be picked.
    var toggle: (() -> Void)?

    private var tint: Color? {
        switch line.kind {
        case .added: Palette.success
        case .removed: Palette.error
        case .context, .noNewline: nil
        }
    }

    private var marker: String {
        switch line.kind {
        case .added: "+"
        case .removed: "−"
        case .context: " "
        case .noNewline: "\\"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Text(line.old.map(String.init) ?? "").frame(width: 44, alignment: .trailing)
            Text(line.new.map(String.init) ?? "").frame(width: 44, alignment: .trailing)
            Text(isPicked ? "●" : marker)
                .frame(width: 24)
                .foregroundStyle(isPicked ? Palette.accent : (tint ?? Palette.inkTertiary))
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(line.kind == .noNewline ? Palette.inkTertiary : Palette.ink)
                .italic(line.kind == .noNewline)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: Space.l)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.fcCode)
        .foregroundStyle(Palette.inkTertiary)
        .padding(.vertical, 1)
        .background((tint ?? .clear).opacity(isPicked ? 0.3 : 0.14))
        .contentShape(.rect)
        .onTapGesture { toggle?() }
        .help(toggle == nil ? "" : "Click to pick this line; then stage, unstage or discard only what is picked")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(line.kind == .added ? "Added" : line.kind == .removed ? "Removed" : "Unchanged"): \(line.text)"
        )
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityAddTraits(toggle == nil ? [] : .isButton)
        .accessibilityHint(toggle == nil ? "" : "Picks the line to stage, unstage or discard on its own")
        .accessibilityAction { toggle?() }
    }
}

/// Several files' changes, read-only: the edits of one step of a session, or a branch against its base.
struct GitReviewPanel: View {
    @Environment(ProjectModel.self) private var project
    let review: ChangesModel.Review

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Text(review.title).font(.fcHeading).foregroundStyle(Palette.ink).lineLimit(1)
                Text(review.detail).font(.fcCaption).foregroundStyle(Palette.inkSecondary).lineLimit(1)
                Spacer()
                Text("\(review.files.count) file\(review.files.count == 1 ? "" : "s")")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                Button("Close") { project.changes.closeDiff() }
                    .buttonStyle(QuietButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Space.m)
            .frame(height: 40)
            .background(Palette.surface)
            Rectangle().fill(Palette.line).frame(height: 1)
            if review.files.isEmpty {
                Text("No differences.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(Space.xl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                GeometryReader { geometry in
                    ScrollView([.vertical, .horizontal]) {
                        // One flat list with its own ids: nested lists numbered from zero each would give
                        // the lazy stack rows it cannot tell apart.
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Self.rows(of: review)) { row in
                                switch row.content {
                                case .file(let file): fileHeader(file)
                                case .note(let text):
                                    Text(text)
                                        .font(.code(size: 11))
                                        .foregroundStyle(Palette.inkTertiary)
                                        .padding(.horizontal, Space.m)
                                        .padding(.vertical, 3)
                                case .line(let line): GitDiffLineRow(line: line)
                                }
                            }
                        }
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
                    }
                }
            }
        }
        .background(Palette.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Changes: \(review.title)")
    }

    struct Row: Identifiable {
        enum Content {
            case file(GitDiff.FileDiff)
            case note(String)
            case line(GitDiffPanel.NumberedLine)
        }

        let id: Int
        let content: Content
    }

    static func rows(of review: ChangesModel.Review) -> [Row] {
        var contents: [Row.Content] = []
        for file in review.files {
            contents.append(.file(file))
            if file.isBinary { contents.append(.note("Binary file")) }
            if file.hunks.isEmpty, !file.isBinary {
                contents.append(.note("No line-by-line record of this change. Open the file to see it."))
            }
            for hunk in file.hunks {
                contents.append(.note(hunk.header))
                contents += GitDiffPanel.numbered(hunk).map { .line($0) }
            }
        }
        return contents.enumerated().map { Row(id: $0.offset, content: $0.element) }
    }

    private func fileHeader(_ file: GitDiff.FileDiff) -> some View {
        let added = file.hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .added }.count }
        let removed = file.hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .removed }.count }
        return HStack(spacing: Space.s) {
            Text(file.path).font(.fcCode.weight(.semibold)).foregroundStyle(Palette.ink)
            Text("+\(added)").font(.code(size: 11)).foregroundStyle(Palette.success)
            Text("−\(removed)").font(.code(size: 11)).foregroundStyle(Palette.error)
            if file.status == .added { Text("new file").font(.fcCaption).foregroundStyle(Palette.inkSecondary) }
            if file.status == .deleted { Text("deleted").font(.fcCaption).foregroundStyle(Palette.inkSecondary) }
            Button("Open File") {
                project.changes.closeDiff()
                let path = file.path
                project.open(
                    path.hasPrefix("/") ? URL(fileURLWithPath: path) : project.changesRoot.appendingPathComponent(path))
            }
            .buttonStyle(QuietButtonStyle())
            .controlSize(.small)
            .disabled(file.status == .deleted)
            Spacer()
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface)
    }
}
