import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

// Moving over from Claude Code in a terminal: the conversations it has saved for this project are
// brought in as sessions here. Nothing is copied or changed. A session brought in is a row that
// hands its conversation to `claude --resume` when it is picked.
extension SessionsModel {
    /// Whether one of the open sessions already holds this conversation.
    func holds(_ session: SessionSummary) -> Bool {
        claudeTabs.contains { $0.currentSessionID == session.id }
    }

    /// Adds the conversations as sessions waiting to be resumed, in the order given, and shows the
    /// first of them. Ones already open, and ones whose id `--resume` could not take, are passed over.
    /// Returns how many were added.
    @discardableResult
    func importFromClaudeCode(_ sessions: [SessionSummary]) -> Int {
        var added: [SessionTab] = []
        for session in sessions where !holds(session) {
            guard let sessionID = UUID(uuidString: session.id) else { continue }
            // A session of another folder of the workspace is resumed there, where Claude Code keeps it.
            let lineage = session.projectFolder.flatMap { folder in
                folder.path == root.path ? nil : SessionLineage(folderPath: folder.path)
            }
            let tab = SessionTab(kind: .claude(sessionID: sessionID), fallbackTitle: session.title, lineage: lineage)
            tab.noteConversation(at: session.file.path, named: session.title)
            adopt(tab)
            added.append(tab)
        }
        guard let first = added.first else { return 0 }
        panels.claudeVisible = true
        activeClaudeID = first.id
        sessionsChanged()
        return added.count
    }
}

/// "Import from Claude Code": the project's saved conversations, to tick and bring in.
struct SessionImportSheet: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []
    @State private var query = ""
    @State private var hasChosenDefaults = false

    /// What a first look ticks: the conversations of the last week, which are the ones in use.
    private static let recent: TimeInterval = 7 * 24 * 60 * 60

    private var candidates: [SessionSummary] {
        let words = query.trimmingCharacters(in: .whitespaces)
        return project.navigator.history.filter { session in
            words.isEmpty || session.title.localizedCaseInsensitiveContains(words)
                || (session.gitBranch?.localizedCaseInsensitiveContains(words) ?? false)
        }
    }

    private func isOpen(_ session: SessionSummary) -> Bool { project.sessions.holds(session) }

    private var importable: [SessionSummary] { candidates.filter { !isOpen($0) } }

    var body: some View {
        let navigator = project.navigator
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Import sessions from Claude Code").font(.fcTitle).foregroundStyle(Palette.ink)
                Text(
                    "Conversations Claude Code has saved for this project, from a terminal or anywhere else. "
                        + "Each one you bring in becomes a session here and carries on where it stopped when "
                        + "you pick it. The conversations stay where Claude Code keeps them."
                )
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.s) {
                TextField("Filter by name or branch", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Filter conversations")
                Button("Last 7 days") { choose(importable.filter(isRecent)) }.buttonStyle(QuietButtonStyle())
                Button("All") { choose(importable) }.buttonStyle(QuietButtonStyle())
                Button("None") { chosen = [] }.buttonStyle(QuietButtonStyle())
            }
            list(isLoading: !navigator.hasLoadedHistory)
            HStack(spacing: Space.s) {
                Text(summary).font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(QuietButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(chosen.isEmpty ? "Import" : "Import \(chosen.count)") { importChosen() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
            }
        }
        .padding(Space.xl)
        .frame(width: 560, height: 520)
        .background(Palette.surface)
        .task(id: project.claudeDirectory) {
            navigator.useClaudeDirectory(project.claudeDirectory)
            navigator.refreshHistory()
        }
        .onChange(of: navigator.history) { _, _ in chooseDefaults() }
        .onAppear(perform: chooseDefaults)
    }

    private var summary: String {
        let open = project.navigator.history.count(where: isOpen)
        let total = project.navigator.history.count
        guard total > 0 else { return "" }
        return "\(total) saved" + (open > 0 ? ", \(open) already open here" : "")
    }

    @ViewBuilder
    private func list(isLoading: Bool) -> some View {
        let sessions = candidates
        Group {
            if sessions.isEmpty {
                Text(
                    isLoading
                        ? "Reading Claude Code's sessions…"
                        : (query.isEmpty
                            ? "Claude Code has no saved conversations for this project."
                            : "No conversation matches.")
                )
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .padding(Space.m)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(sessions) { session in
                            ImportRow(
                                session: session, isOpen: isOpen(session), isChosen: chosen.contains(session.id),
                                folderTag: session.projectFolder.map { app.tag(for: $0) }
                            ) {
                                chosen.formSymmetricDifference([session.id])
                            }
                        }
                    }
                }
            }
        }
        .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
    }

    private func isRecent(_ session: SessionSummary) -> Bool {
        session.modifiedAt.timeIntervalSinceNow > -Self.recent
    }

    private func choose(_ sessions: [SessionSummary]) { chosen = Set(sessions.map(\.id)) }

    /// Once, when the list first has something in it.
    private func chooseDefaults() {
        guard !hasChosenDefaults, !project.navigator.history.isEmpty else { return }
        hasChosenDefaults = true
        choose(importable.filter(isRecent))
    }

    private func importChosen() {
        // Oldest first, so the rows end with the conversation that was worked on last.
        let sessions = project.navigator.history.filter { chosen.contains($0.id) }.reversed()
        project.navigator.isShowingHistory = false
        project.navigator.close()
        project.sessions.importFromClaudeCode(Array(sessions))
        dismiss()
    }
}

private struct ImportRow: View {
    let session: SessionSummary
    let isOpen: Bool
    let isChosen: Bool
    let folderTag: ProjectTag?
    let toggle: () -> Void
    @State private var isHovered = false

    private var details: String {
        var parts = [session.modifiedAt.formatted(.relative(presentation: .named))]
        parts.append("\(session.promptCount) prompt\(session.promptCount == 1 ? "" : "s")")
        if let branch = session.gitBranch, !branch.isEmpty { parts.append(branch) }
        if isOpen { parts.append("open here") }
        return parts.joined(separator: "   ")
    }

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: Space.s) {
                Image(systemName: isOpen ? "checkmark.square" : (isChosen ? "checkmark.square.fill" : "square"))
                    .font(.system(size: 13))
                    .foregroundStyle(isChosen && !isOpen ? Palette.accent : Palette.inkTertiary)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.title)
                        .font(.fcBody)
                        .foregroundStyle(isOpen ? Palette.inkTertiary : Palette.ink)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if let folder = session.projectFolder, let folderTag {
                            ProjectTagMark(tag: folderTag, size: 7)
                            Text(folder.lastPathComponent).foregroundStyle(Palette.inkSecondary)
                        }
                        Text(details).foregroundStyle(Palette.inkTertiary)
                    }
                    .font(.fcCaption)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, 7)
            .background(isHovered && !isOpen ? Palette.raised.opacity(0.6) : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(isOpen)
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(session.title), \(details)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
