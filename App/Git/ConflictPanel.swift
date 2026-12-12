import DesignSystem
import FingerCodeCore
import GitKit
import SwiftUI

extension ChangesModel {
    /// Writes the resolved text over the conflicted file and stages it.
    func saveResolution(_ text: String, of path: String, in project: ProjectModel) async {
        await run(project) { git in
            try Data(text.utf8).write(to: project.changesRoot.appendingPathComponent(path), options: .atomic)
            try await git.markResolved(paths: [path], at: project.changesRoot)
        }
        if failure == nil { closeDiff() }
    }
}

extension ProjectModel {
    /// Hands a conflicted file to a session: into the open session's prompt, or as a new delegated task.
    func askSessionToResolve(_ path: String, conflicts: [ConflictText.Conflict]) {
        let mention = ComposerState.reference(to: root.appendingPathComponent(path).path, projectRoot: root.path)
        let sides = conflicts.first.map { " between \($0.oursLabel) and \($0.theirsLabel)" } ?? ""
        let count = conflicts.count == 1 ? "1 merge conflict" : "\(conflicts.count) merge conflicts"
        let task =
            "\(mention) has \(count)\(sides). Resolve them keeping the intent of both sides, remove the conflict "
            + "markers, and do not stage or commit the file: I will review it first.\n"
        if let tab = sessions.activeClaude {
            tab.composer.draft = task
            tab.composer.requestFocus()
        } else {
            beginDelegation(task: task)
        }
    }
}

/// A conflicted file, one conflict at a time in three columns: mine, the result, theirs.
struct ConflictPanel: View {
    @Environment(ProjectModel.self) private var project
    let path: String
    @State private var text: ConflictText?
    @State private var note: String?
    @State private var choices: [Int: ConflictText.Choice] = [:]

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Palette.line).frame(height: 1)
            if let note {
                Text(note)
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(Space.xl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let text {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.l) {
                        ForEach(Array(text.conflicts.enumerated()), id: \.offset) { index, conflict in
                            ConflictCard(
                                number: index + 1, total: text.conflicts.count, conflict: conflict,
                                choice: Binding(get: { choices[index] }, set: { choices[index] = $0 }))
                        }
                    }
                    .padding(Space.l)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conflicts in \(path)")
        .task(id: path) { load() }
    }

    /// One row when it fits; otherwise the file above its actions, and in a narrow editor the two
    /// secondary actions fold into a menu.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) {
                title
                Spacer(minLength: Space.s)
                actions(isCompact: false)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                title
                HStack(spacing: Space.s) { actions(isCompact: false) }
            }
            VStack(alignment: .leading, spacing: Space.s) {
                title
                HStack(spacing: Space.s) { actions(isCompact: true) }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var total: Int { text?.conflicts.count ?? 0 }

    private var title: some View {
        HStack(spacing: Space.s) {
            Text(path).font(.fcCode).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
            if total > 0 {
                Text("\(choices.count) of \(total) decided")
                    .font(.fcCaption)
                    .foregroundStyle(choices.count == total ? Palette.success : Palette.inkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.raised, in: .capsule)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func actions(isCompact: Bool) -> some View {
        if isCompact {
            Menu("More") {
                Button("Ask a Session") { askSession() }.disabled(total == 0)
                Button("Open File") { openFile() }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        } else {
            Button("Ask a Session") { askSession() }
                .buttonStyle(QuietButtonStyle())
                .disabled(total == 0)
                .help("Put the file and a description of the conflict into a session's prompt")
                .fixedSize()
            Button("Open File") { openFile() }
                .buttonStyle(QuietButtonStyle())
                .fixedSize()
        }
        Button("Close") { project.changes.closeDiff() }
            .buttonStyle(QuietButtonStyle())
            .fixedSize()
            .accessibilityLabel("Close conflicts")
        Button("Save Resolved") {
            guard let text else { return }
            let resolved = text.resolved(with: choices)
            Task { await project.changes.saveResolution(resolved, of: path, in: project) }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(total == 0 || choices.count < total)
        .fixedSize()
        .help("Write the result to the file and mark it resolved (staged)")
        .accessibilityLabel("Save and mark resolved")
    }

    private func askSession() { project.askSessionToResolve(path, conflicts: text?.conflicts ?? []) }

    private func openFile() {
        project.changes.closeDiff()
        project.open(project.changesRoot.appendingPathComponent(path))
    }

    private func load() {
        choices = [:]
        guard let content = try? String(contentsOf: project.changesRoot.appendingPathComponent(path), encoding: .utf8)
        else {
            note = "This file cannot be shown as text. Take one side whole from the Changes list."
            return
        }
        let parsed = ConflictText(content)
        text = parsed
        note =
            parsed.conflicts.isEmpty
            ? "No conflict markers are left in this file. Mark it resolved in the Changes list." : nil
    }
}

private struct ConflictCard: View {
    let number: Int
    let total: Int
    let conflict: ConflictText.Conflict
    @Binding var choice: ConflictText.Choice?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.s) {
                    label
                    Spacer(minLength: Space.s)
                    pick("Use Mine", .ours)
                    pick("Use Theirs", .theirs)
                    pick("Use Both", .both)
                }
                VStack(alignment: .leading, spacing: Space.s) {
                    label
                    HStack(spacing: Space.s) {
                        pick("Mine", .ours)
                        pick("Theirs", .theirs)
                        pick("Both", .both)
                    }
                }
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(Palette.line).frame(height: 1)
            HStack(alignment: .top, spacing: 0) {
                column("MINE", conflict.oursLabel, conflict.ours, tint: Palette.accent, isUsed: choice != .theirs)
                Rectangle().fill(Palette.line).frame(width: 1)
                column(
                    "RESULT", choice == nil ? "not decided" : "to be saved",
                    choice.map { ConflictText.text(of: conflict, taking: $0) }, tint: Palette.success, isUsed: true)
                Rectangle().fill(Palette.line).frame(width: 1)
                column("THEIRS", conflict.theirsLabel, conflict.theirs, tint: Palette.warning, isUsed: choice != .ours)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .background(Palette.surface, in: .rect(cornerRadius: Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conflict \(number) of \(total)")
    }

    private var label: some View {
        Text("CONFLICT \(number) OF \(total)")
            .font(.code(size: 10))
            .tracking(1)
            .foregroundStyle(choice == nil ? Palette.error : Palette.inkTertiary)
            .fixedSize()
    }

    private func pick(_ title: String, _ value: ConflictText.Choice) -> some View {
        Button(title) { choice = choice == value ? nil : value }
            .buttonStyle(QuietButtonStyle())
            .controlSize(.small)
            .fixedSize()
            .accessibilityLabel(title.hasPrefix("Use") ? title : "Use \(title)")
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control)
                    .strokeBorder(choice == value ? Palette.accent : .clear, lineWidth: 1.5)
            )
            .accessibilityAddTraits(choice == value ? .isSelected : [])
    }

    private func column(_ title: String, _ label: String, _ text: String?, tint: Color, isUsed: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: 6) {
                Rectangle().fill(tint).frame(width: 2, height: 10)
                Text(title).font(.code(size: 10)).tracking(1).foregroundStyle(Palette.inkSecondary)
                Text(label).font(.fcCaption).foregroundStyle(Palette.inkTertiary).lineLimit(1).truncationMode(.middle)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(shown(text))
                    .font(.fcCode)
                    .foregroundStyle(text == nil ? Palette.inkTertiary : Palette.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.bottom, Space.s)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(isUsed ? 1 : 0.45)
        .accessibilityElement(children: .combine)
    }

    /// The side's lines without the last line break; an empty side says so.
    private func shown(_ text: String?) -> String {
        guard let text else { return "Choose Mine, Theirs or Both." }
        let trimmed = text.hasSuffix("\n") ? String(text.dropLast()) : text
        return trimmed.isEmpty ? "(no lines)" : trimmed
    }
}
