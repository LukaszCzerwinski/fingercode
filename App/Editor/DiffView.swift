import DesignSystem
import EditorKit
import SwiftUI

/// How diffs are laid out; one choice for every diff in the app.
enum DiffLayout: String, CaseIterable {
    case unified, split

    static let storageKey = "diffLayout"

    var title: String { self == .unified ? "Unified" : "Side by Side" }
}

/// The switch between the two layouts, for a diff panel's header.
struct DiffLayoutSwitch: View {
    @AppStorage(DiffLayout.storageKey) private var layout = DiffLayout.unified

    var body: some View {
        Picker("Diff layout", selection: $layout) {
            Image(systemName: "rectangle.grid.1x2").tag(DiffLayout.unified).help("Unified")
            Image(systemName: "rectangle.split.2x1").tag(DiffLayout.split).help("Side by side")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .controlSize(.small)
        .accessibilityLabel("Diff layout")
    }
}

/// A line diff with old and new line numbers: unified (removed lines above added ones) or in two columns,
/// as chosen with `DiffLayoutSwitch`.
struct DiffView: View {
    let diff: LineDiff
    @AppStorage(DiffLayout.storageKey) private var layout = DiffLayout.unified

    var body: some View {
        GeometryReader { geometry in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(diff.hunks) { hunk in
                        if hunk.id > 0 {
                            Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, Space.s)
                        }
                        if layout == .split {
                            SideBySideRows(lines: hunk.lines, viewportWidth: geometry.size.width)
                        } else {
                            ForEach(hunk.lines) { line in DiffLineRow(line: line) }
                        }
                    }
                }
                .padding(.vertical, Space.s)
                // Rows are at least as wide as the viewport so their tint reaches the edge.
                .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
            }
        }
        .background(Palette.canvas)
    }
}

private struct DiffLineRow: View {
    let line: DiffLine

    private var tint: Color? {
        switch line.kind {
        case .added: Palette.success
        case .removed: Palette.error
        case .context: nil
        }
    }

    private var marker: String {
        switch line.kind {
        case .added: "+"
        case .removed: "−"
        case .context: " "
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Text(line.oldNumber.map(String.init) ?? "").frame(width: 44, alignment: .trailing)
            Text(line.newNumber.map(String.init) ?? "").frame(width: 44, alignment: .trailing)
            Text(marker).frame(width: 24).foregroundStyle(tint ?? Palette.inkTertiary)
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: Space.l)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.fcCode)
        .foregroundStyle(Palette.inkTertiary)
        .padding(.vertical, 1)
        .background((tint ?? .clear).opacity(0.14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(line.kind == .added ? "Added" : line.kind == .removed ? "Removed" : "Unchanged"): \(line.text)")
    }
}

/// Shown from the conflict banner: what is on disk versus the unsaved buffer.
struct ConflictCompareSheet: View {
    let document: EditorDocument
    let disk: TextFile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let diff = LineDiff(old: disk.text, new: document.text)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("\(document.name) changed on disk")
                    .font(.fcTitle)
                    .foregroundStyle(Palette.ink)
                Text("Red lines are on disk only. Green lines are your unsaved edits.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
            }
            .padding(Space.xl)
            Rectangle().fill(Palette.line).frame(height: 1)
            DiffView(diff: diff)
            Rectangle().fill(Palette.line).frame(height: 1)
            HStack {
                Text("\(diff.removed) on disk only, \(diff.added) yours only")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                Spacer()
                Button("Load from disk") {
                    document.loadFromDisk()
                    dismiss()
                }
                Button("Keep mine") {
                    document.keepMine()
                    dismiss()
                }
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(Space.l)
        }
        .frame(minWidth: 720, idealWidth: 860, minHeight: 460, idealHeight: 560)
        .background(Palette.surface)
    }
}

/// Diff lines in two columns of equal width: old on the left, new on the right.
struct SideBySideRows: View {
    let lines: [DiffLine]
    let viewportWidth: CGFloat

    var body: some View {
        let rows = SideBySide.rows(for: lines)
        // Wide enough for the longest line on either side, and never less than half the viewport.
        let longest = lines.map(\.text.count).max() ?? 0
        // The vertical scroller takes a little of the viewport.
        let column = max((viewportWidth - 16) / 2, CGFloat(longest) * 7.3 + 76)
        ForEach(rows) { row in
            HStack(spacing: 0) {
                cell(row.left, tint: Palette.error, width: column)
                Rectangle().fill(Palette.line).frame(width: 1)
                cell(row.right, tint: Palette.success, width: column - 1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Old: \(row.left?.text ?? "nothing"). New: \(row.right?.text ?? "nothing")")
        }
    }

    private func cell(_ cell: SideBySideRow.Cell?, tint: Color, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text(cell.map { String($0.number) } ?? "")
                .frame(width: 44, alignment: .trailing)
                .foregroundStyle(Palette.inkTertiary)
            Text(cell.map { $0.text.isEmpty ? " " : $0.text } ?? " ")
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.leading, Space.m)
            Spacer(minLength: 0)
        }
        .font(.fcCode)
        .padding(.vertical, 1)
        .frame(width: width, alignment: .leading)
        .background(
            cell == nil ? Palette.surface.opacity(0.6) : (cell?.isChanged == true ? tint.opacity(0.14) : .clear))
    }
}
