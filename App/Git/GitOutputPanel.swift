import DesignSystem
import GitKit
import SwiftUI

/// Every git command FingerCode ran in this project since the app started: what, how long, and what git
/// answered when it failed. Nothing here is hidden from the user's own terminal: these are the commands.
struct GitOutputPanel: View {
    @Environment(ProjectModel.self) private var project
    @State private var entries: [GitCommandLog.Entry] = []
    @AppStorage("gitOutputShowsReads") private var showsReads = false

    /// Commands that only look. They run on every refresh and would bury the ones that change something.
    private static let reads: Set<String> = [
        "status", "rev-parse", "diff", "log", "for-each-ref", "ls-files", "blame", "show", "config", "rev-list",
        "symbolic-ref", "merge-base", "cat-file", "check-ignore", "ls-tree", "describe", "remote",
    ]

    static func isRead(_ entry: GitCommandLog.Entry) -> Bool {
        let words = entry.arguments.drop { $0.hasPrefix("-") }
        guard let command = words.first else { return true }
        if ["worktree", "stash", "branch"].contains(command) {
            let action = words.dropFirst().first ?? "list"
            return action == "list" || action.hasPrefix("-")
        }
        return reads.contains(command)
    }

    private var shown: [GitCommandLog.Entry] {
        let root = project.changesRoot.standardizedFileURL.path
        return entries.filter { entry in
            guard let directory = entry.directory?.standardizedFileURL.path else { return false }
            return (directory == root || directory.hasPrefix(root + "/")) && (showsReads || !Self.isRead(entry))
        }
    }

    var body: some View {
        let shown = shown
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Text("Git Output").font(.fcHeading).foregroundStyle(Palette.ink)
                Text("\(shown.count) commands")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.raised, in: .capsule)
                Spacer()
                Toggle("Show read-only commands", isOn: $showsReads)
                    .toggleStyle(.checkbox)
                    .font(.fcCaption)
                Button("Clear") {
                    project.app.gitLog.clear()
                    entries = []
                }
                .buttonStyle(QuietButtonStyle())
                Button("Close") { project.changes.closeDiff() }
                    .buttonStyle(QuietButtonStyle())
                    .accessibilityLabel("Close Git Output")
            }
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.s)
            Rectangle().fill(Palette.line).frame(height: 1)
            if shown.isEmpty {
                Text(
                    showsReads
                        ? "No git command has run in this project yet."
                        : "Nothing has changed the repository yet. Commits, staging, fetches and the like appear here."
                )
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .padding(Space.xl)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // Newest first: what was just done is what one comes here to see.
                        ForEach(shown.reversed()) { entry in GitOutputRow(entry: entry) }
                    }
                    .padding(.vertical, Space.s)
                }
            }
        }
        .background(Palette.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Git Output")
        .task {
            // The log is filled from background queues; look at it while the panel is open.
            while !Task.isCancelled {
                let latest = project.app.gitLog.entries
                if latest.last?.id != entries.last?.id || latest.count != entries.count { entries = latest }
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
    }
}

private struct GitOutputRow: View {
    let entry: GitCommandLog.Entry

    private var outcome: (text: String, color: Color) {
        switch entry.status {
        case 0: ("ok", Palette.success)
        case .some(let status): ("exit \(status)", Palette.error)
        case nil: ("stopped", Palette.error)
        }
    }

    private var milliseconds: Int {
        let parts = entry.duration.components
        return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(entry.startedAt.formatted(date: .omitted, time: .standard))
                    .foregroundStyle(Palette.inkTertiary)
                Text("git " + entry.arguments.joined(separator: " "))
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .lineLimit(2)
                Spacer(minLength: Space.s)
                Text("\(milliseconds) ms").foregroundStyle(Palette.inkTertiary)
                Text(outcome.text).foregroundStyle(outcome.color)
            }
            if !entry.stderr.isEmpty {
                Text(entry.stderr)
                    .foregroundStyle(entry.succeeded ? Palette.inkSecondary : Palette.error)
                    .textSelection(.enabled)
                    .padding(.leading, Space.xl)
            }
        }
        .font(.code(size: 11.5))
        .padding(.horizontal, Space.l)
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}
