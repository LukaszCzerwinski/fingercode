import ClaudeBridge
import DesignSystem
import SwiftUI

/// What the installed Claude Code brought: what this app took in from it, what it cannot work with,
/// Claude Code's own release notes, and (when asked for) a summary written by Claude Code itself.
struct ClaudeCodeNewsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ClaudeCodeModel.consentKey) private var consent = ClaudeCodeModel.BriefingConsent.ask.rawValue

    private var model: ClaudeCodeModel { app.claudeCode }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Palette.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    if !model.issues.isEmpty { IssueList(issues: model.issues) }
                    if let changes = model.changes, !changes.isEmpty { ChangeList(changes: changes) }
                    OlderSessions()
                    if consent != ClaudeCodeModel.BriefingConsent.never.rawValue { BriefingBlock() }
                    ReleaseNotes(releases: model.releases, installed: model.version)
                }
                .padding(Space.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 620, idealWidth: 700, minHeight: 480, idealHeight: 680)
        .background(Palette.canvas)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Space.l) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text("Claude Code").font(.fcTitle).foregroundStyle(Palette.ink)
                    if let from = model.changes?.from, let to = model.version, from < to {
                        Text("\(from.description) → \(to.description)")
                            .font(.code(size: 15)).foregroundStyle(Palette.accent)
                    } else if let version = model.version {
                        Text(version.description).font(.code(size: 15)).foregroundStyle(Palette.inkSecondary)
                    }
                }
                Text(subtitle).font(.fcCaption).foregroundStyle(Palette.inkSecondary)
            }
            Spacer(minLength: Space.l)
            if model.isReading { ProgressView().controlSize(.small) }
            if model.hasNews {
                Button("Got It") {
                    model.acknowledge()
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .help("Stop pointing at this update")
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.l)
        .background(Palette.surface)
    }

    private var subtitle: String {
        guard model.version != nil else { return "Not found on this Mac." }
        return model.hasNews
            ? "It updated itself. What it offers now was read from it, and is already in use here."
            : "What it offers is read from it each time it changes."
    }
}

// MARK: What changed

/// The update as a diff: one line per thing added or taken away, by kind.
private struct ChangeList: View {
    let changes: CLIChanges

    private var lines: [(kind: String, name: String, isAdded: Bool)] {
        let parts: [(String, CLIChanges.Difference)] = [
            ("model", changes.models), ("effort", changes.effortLevels), ("mode", changes.permissionModes),
            ("command", changes.commands), ("option", changes.options), ("subcommand", changes.subcommands),
            ("hook event", changes.hookEvents),
        ]
        return parts.flatMap { kind, difference in
            difference.added.map { (kind, kind == "command" ? "/" + $0 : $0, true) }
                + difference.removed.map { (kind, kind == "command" ? "/" + $0 : $0, false) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            BlockHeading("Taken in from this version")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text(line.isAdded ? "+" : "−")
                            .font(.code(size: 12).weight(.bold))
                            .foregroundStyle(line.isAdded ? Palette.success : Palette.error)
                            .frame(width: 12)
                        Text(line.kind)
                            .font(.code(size: 11))
                            .foregroundStyle(Palette.inkTertiary)
                            .frame(width: 84, alignment: .leading)
                        Text(line.name).font(.code(size: 12)).foregroundStyle(Palette.ink).textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, 4)
                    .background((line.isAdded ? Palette.success : Palette.error).opacity(0.07))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(line.isAdded ? "Added" : "Removed") \(line.kind) \(line.name)")
                }
            }
            .clipShape(.rect(cornerRadius: Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
            Text("Found by asking the new version itself. The pickers and the prompt's commands follow it already.")
                .font(.fcCaption).foregroundStyle(Palette.inkTertiary)
        }
    }
}

private struct IssueList: View {
    let issues: [CLICompatibilityIssue]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            BlockHeading("Needs a newer FingerCode, or a newer Claude Code")
            ForEach(issues) { issue in
                HStack(alignment: .top, spacing: Space.s) {
                    Image(systemName: issue.severity == .broken ? "xmark.octagon" : "exclamationmark.triangle")
                        .font(.system(size: 12))
                        .foregroundStyle(issue.severity == .broken ? Palette.error : Palette.warning)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.title).font(.fcHeading).foregroundStyle(Palette.ink)
                        Text(issue.detail).font(.fcCaption).foregroundStyle(Palette.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Sessions that were started before the update keep running the old version.
private struct OlderSessions: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let older = app.openProjects.flatMap(\.sessions.sessionsOnOlderVersion)
        if !older.isEmpty, let version = app.claudeCode.version {
            let idle = older.filter(\.isAtPrompt).count
            HStack(alignment: .center, spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        older.count == 1
                            ? "1 session still runs the older version"
                            : "\(older.count) sessions still run the older version"
                    )
                    .font(.fcHeading).foregroundStyle(Palette.ink)
                    Text(
                        "A session keeps the version it started with. Started again, it continues the same "
                            + "conversation on \(version.description)."
                    )
                    .font(.fcCaption).foregroundStyle(Palette.inkSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Space.m)
                Button(idle == older.count ? "Restart Them" : "Restart the \(idle) at Their Prompt") {
                    for project in app.openProjects { project.sessions.restartSessionsOnOlderVersion() }
                }
                .buttonStyle(QuietButtonStyle())
                .disabled(idle == 0)
                .help(idle == 0 ? "They are all at work; wait until one is back at its prompt" : "")
            }
            .padding(Space.m)
            .background(Palette.surface, in: .rect(cornerRadius: Radius.panel))
            .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line))
        }
    }
}

// MARK: Claude Code's own summary

private struct BriefingBlock: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let model = app.claudeCode
        VStack(alignment: .leading, spacing: Space.s) {
            BlockHeading("What it means for your work here")
            if let briefing = model.briefing, briefing.version == model.version {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text(briefing.headline).font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    ForEach(briefing.highlights) { highlight in
                        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                            Text(highlight.kind.rawValue.uppercased())
                                .font(.code(size: 9.5)).tracking(0.8)
                                .foregroundStyle(tint(highlight.kind))
                                .frame(width: 66, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(highlight.title).font(.fcHeading).foregroundStyle(Palette.ink)
                                Text(inline(highlight.detail)).font(.fcBody).foregroundStyle(Palette.inkSecondary)
                                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text(
                        "Written by your Claude Code\(briefing.model.map { " (\($0))" } ?? "") from the notes below, "
                            + briefing.writtenAt.formatted(date: .abbreviated, time: .shortened)
                            + ". It may be wrong; the notes are the source."
                    )
                    .font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                }
            } else {
                HStack(alignment: .center, spacing: Space.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ask Claude Code to sum this update up")
                            .font(.fcHeading).foregroundStyle(Palette.ink)
                        Text(
                            "One prompt on your account\(model.briefingModel.map { ", to \($0)" } ?? ""). It is given "
                                + "the notes below and no tools, and the conversation is not saved."
                        )
                        .font(.fcCaption).foregroundStyle(Palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        if let error = model.briefingError {
                            Text(error).font(.fcCaption).foregroundStyle(Palette.error)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }
                    Spacer(minLength: Space.m)
                    if model.isBriefing {
                        ProgressView().controlSize(.small)
                        Text("Asking…").font(.fcCaption).foregroundStyle(Palette.inkSecondary)
                    } else {
                        Button("Summarise") { Task { await model.writeBriefing() } }
                            .buttonStyle(QuietButtonStyle())
                            .disabled(model.releases.isEmpty && model.changes == nil)
                    }
                }
                .padding(Space.m)
                .background(Palette.surface, in: .rect(cornerRadius: Radius.panel))
                .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line))
            }
        }
    }

    private func tint(_ kind: CLIBriefing.Highlight.Kind) -> Color {
        switch kind {
        case .new: Palette.success
        case .changed: Palette.working
        case .fixed: Palette.inkSecondary
        case .attention: Palette.warning
        }
    }
}

// MARK: Release notes

private struct ReleaseNotes: View {
    let releases: [CLIChangelog.Release]
    let installed: CLIVersion?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                BlockHeading("Claude Code's release notes")
                Spacer()
                Link("All versions", destination: CLIChangelog.publicPage)
                    .font(.fcCaption).foregroundStyle(Palette.accent)
                    .help("Opens code.claude.com in your browser")
            }
            if releases.isEmpty {
                Text(
                    installed == nil
                        ? "No Claude Code to read notes for."
                        : "Claude Code keeps no notes for this version on this Mac yet. It fetches them itself; "
                            + "the link opens them in your browser."
                )
                .font(.fcBody).foregroundStyle(Palette.inkSecondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(releases) { release in ReleaseBlock(release: release) }
        }
    }
}

/// One release on a spine: its version as the node, what is new and changed beside it (what touches
/// FingerCode first), and folded away the fixes and the notes about other editors, systems and the web.
private struct ReleaseBlock: View {
    let release: CLIChangelog.Release
    @State private var showsFixes = false
    @State private var showsElsewhere = false

    /// What names something FingerCode relies on comes first, among the changes and among the fixes.
    private static func touchingFirst(_ entries: [CLIChangelog.Entry]) -> [CLIChangelog.Entry] {
        entries.filter { $0.touches != nil } + entries.filter { $0.touches == nil }
    }

    var body: some View {
        let here = release.entries.filter { !$0.isElsewhere }
        let rest = Self.touchingFirst(here.filter { $0.kind != .fixed })
        let fixes = Self.touchingFirst(here.filter { $0.kind == .fixed })
        let touchedFixes = fixes.filter { $0.touches != nil }.count
        let elsewhere = release.entries.filter(\.isElsewhere)
        HStack(alignment: .top, spacing: Space.m) {
            VStack(spacing: 4) {
                Circle().strokeBorder(Palette.accent, lineWidth: 1.5).frame(width: 9, height: 9).padding(.top, 4)
                Rectangle().fill(Palette.line).frame(width: 1).frame(maxHeight: .infinity)
            }
            .frame(width: 9)
            VStack(alignment: .leading, spacing: 6) {
                Text(release.version.description).font(.code(size: 13).weight(.bold)).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                ForEach(rest) { entry in NoteLine(entry: entry) }
                Fold(
                    title: (fixes.count == 1 ? "1 fix" : "\(fixes.count) fixes")
                        + (touchedFixes == 0 ? "" : ", \(touchedFixes) in what FingerCode uses"),
                    entries: fixes, isOpen: $showsFixes)
                Fold(
                    title: "\(elsewhere.count) for other editors, systems and the web", entries: elsewhere,
                    isOpen: $showsElsewhere)
            }
            .padding(.bottom, Space.m)
        }
    }
}

/// Notes folded under one line that opens them.
private struct Fold: View {
    let title: String
    let entries: [CLIChangelog.Entry]
    @Binding var isOpen: Bool

    var body: some View {
        if !entries.isEmpty {
            Button {
                isOpen.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Text(title).font(.fcCaption)
                }
                .foregroundStyle(Palette.inkSecondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(isOpen ? "shown" : "hidden")")
            if isOpen { ForEach(entries) { entry in NoteLine(entry: entry) } }
        }
    }
}

private struct NoteLine: View {
    let entry: CLIChangelog.Entry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text((entry.isBreaking ? "Breaking" : entry.kind.title).uppercased())
                .font(.code(size: 9)).tracking(0.6)
                .foregroundStyle(
                    entry.isBreaking ? Palette.warning : entry.kind == .added ? Palette.success : Palette.inkTertiary
                )
                .frame(width: 54, alignment: .leading)
            // What of FingerCode's own use of Claude Code the note is about, then its area.
            (Text(entry.touches.map { "FingerCode · \($0)  " } ?? "").font(.code(size: 10.5))
                .foregroundStyle(Palette.accent)
                + Text(entry.area.map { "\($0)  " } ?? "").font(.code(size: 10.5)).foregroundStyle(Palette.inkTertiary)
                + Text(inline(entry.text)).font(.fcBody).foregroundStyle(Palette.inkSecondary))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .help(entry.touches == nil ? "" : "This note names something FingerCode relies on in Claude Code.")
        .accessibilityElement(children: .combine)
    }
}

// MARK: Shared parts

private struct BlockHeading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .tracking(1.2)
            .foregroundStyle(Palette.inkTertiary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A note's text with its `code` spans set as code.
private func inline(_ text: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
}
