import DesignSystem
import GitKit
import SwiftUI

extension ChangesModel {
    /// One commit as a read-only review: what it changed against its parent.
    func showCommit(_ hash: String, in project: ProjectModel) async {
        do {
            let details = try await project.app.git.commitDetails(hash, at: project.changesRoot)
            let commit = details.commit
            let when = commit.authorDate.formatted(date: .abbreviated, time: .shortened)
            show(
                Review(
                    title: commit.subject,
                    detail: "\(commit.hash.prefix(7)) · \(commit.authorName) · \(when)",
                    files: details.diff.files))
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// The branch's latest commits, under the changes. A commit opens as a review beside the list.
struct CommitHistory: View {
    @Environment(ProjectModel.self) private var project
    @State private var commits: [GitCommit] = []
    @State private var limit = Self.page
    @State private var hasMore = false
    @AppStorage("changesShowHistory") private var isOpen = true
    private static let page = 40

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                Text("HISTORY").font(.code(size: 10)).tracking(1)
                Spacer()
            }
            .foregroundStyle(Palette.inkTertiary)
            .padding(.horizontal, Space.xs)
            .padding(.top, Space.m)
            .padding(.bottom, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(isOpen ? "Hide history" : "Show history")
        .task(id: HistoryKey(status: project.changesStatus, limit: limit, isOpen: isOpen)) { await load() }

        if isOpen {
            ForEach(commits) { commit in
                CommitRow(commit: commit)
            }
            if commits.isEmpty {
                Text("No commits yet.").font(.fcCaption).foregroundStyle(Palette.inkSecondary).padding(Space.xs)
            }
            if hasMore {
                Button("Show older commits") { limit += Self.page }
                    .buttonStyle(.plain)
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(Space.xs)
            }
        }
    }

    private func load() async {
        guard isOpen else { return }
        // One more than shown tells whether there is anything older.
        let found = (try? await project.app.git.log(GitLogQuery(limit: limit + 1), at: project.changesRoot)) ?? []
        guard !Task.isCancelled else { return }
        hasMore = found.count > limit
        commits = Array(found.prefix(limit))
    }

    private struct HistoryKey: Equatable {
        let status: GitStatus?
        let limit: Int
        let isOpen: Bool
    }
}

private struct CommitRow: View {
    @Environment(ProjectModel.self) private var project
    let commit: GitCommit
    @State private var isHovered = false

    var body: some View {
        let isShown = project.changes.review?.detail.hasPrefix(String(commit.hash.prefix(7))) == true
        VStack(alignment: .leading, spacing: 1) {
            Text(commit.subject).font(.fcBody).foregroundStyle(Palette.ink).lineLimit(1)
            // The sidebar is narrow: hash and age always fit, the author gives way first.
            HStack(spacing: 6) {
                Text(commit.hash.prefix(7)).font(.code(size: 10)).foregroundStyle(Palette.accent).fixedSize()
                Text(commit.authorDate, format: .relative(presentation: .named)).lineLimit(1).fixedSize()
                Text(commit.authorName).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(.fcCaption)
            .foregroundStyle(Palette.inkTertiary)
        }
        .padding(.horizontal, Space.xs)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isShown ? Palette.accent.opacity(0.16) : isHovered ? Palette.raised.opacity(0.6) : .clear)
        .clipShape(.rect(cornerRadius: 4))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture { open() }
        .help(commit.refs.isEmpty ? commit.subject : commit.subject + "\n" + commit.refs.joined(separator: ", "))
        .contextMenu {
            Button("Copy Commit Hash") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(commit.hash, forType: .string)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Commit \(commit.hash.prefix(7)): \(commit.subject)")
        .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { open() }
    }

    private func open() { Task { await project.changes.showCommit(commit.hash, in: project) } }
}

/// Who last changed the line the cursor is on, in the status bar. Shown for a saved file only: unsaved
/// edits move lines, and a guess would be worse than nothing.
struct BlameStatusItem: View {
    @Environment(ProjectModel.self) private var project
    let document: EditorDocument

    var body: some View {
        if !document.isDirty, let range = document.blame.first(where: { $0.lines.contains(document.cursorLine) }) {
            if range.isUncommitted {
                Text("Not committed yet")
            } else {
                Button {
                    Task { await project.changes.showCommit(range.commit, in: project) }
                } label: {
                    Text("\(range.authorName), \(range.authorDate.formatted(.relative(presentation: .named)))")
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("\(range.summary)\n\(range.commit.prefix(7)). Click to see what the commit changed.")
                .accessibilityLabel("Line last changed by \(range.authorName): \(range.summary)")
            }
        }
    }
}
