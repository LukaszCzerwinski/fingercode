import ClaudeBridge
import FingerCodeCore
import Foundation

/// A row offered while writing a prompt: a project file for an `@mention`, a turn of another
/// conversation for a `#reference`, or a `/command` of the session.
struct ComposerSuggestion: Identifiable, Equatable {
    enum Kind: Equatable {
        case file(path: String)
        /// A file of a folder linked into the workspace, by its full path.
        case linkedFile(path: String)
        case turn(TurnReference, transcript: URL, sessionTitle: String)
        case command(name: String)
        case template(text: String)
    }

    var id: String
    var title: String
    var detail: String
    var kind: Kind

    /// A folder path is cut at its start, so the part nearest the file stays; a title at its end.
    var truncatesAtHead: Bool {
        if case .file = kind { return true }
        return false
    }

    static func command(_ command: SlashCommand) -> ComposerSuggestion {
        let origin = command.source == .builtIn ? "" : "  ·  \(command.source.rawValue)"
        return ComposerSuggestion(
            id: "/" + command.name, title: "/" + command.name, detail: command.detail + origin,
            kind: .command(name: command.name))
    }

    static func template(_ template: PromptTemplate) -> ComposerSuggestion {
        ComposerSuggestion(
            id: "template:" + template.name, title: template.name, detail: template.summary + "  ·  template",
            kind: .template(text: template.text))
    }

    static func linkedFile(_ file: LinkedFile) -> ComposerSuggestion {
        ComposerSuggestion(
            id: file.id, title: (file.result.path as NSString).lastPathComponent,
            detail: file.folder.lastPathComponent + "/" + (file.result.path as NSString).deletingLastPathComponent
                + "  ·  workspace",
            kind: .linkedFile(path: file.url.path))
    }

    static func file(_ path: String) -> ComposerSuggestion {
        ComposerSuggestion(
            id: path, title: (path as NSString).lastPathComponent,
            detail: (path as NSString).deletingLastPathComponent, kind: .file(path: path))
    }
}

/// Finds turns to refer to from the composer. With nothing typed after the `#` it offers the latest
/// reply of every other running session (in any open project) and of the project's recent sessions;
/// with a query it searches all saved sessions of the project.
@MainActor
enum ReferencePicker {
    private struct Source: Sendable {
        var sessionID: String
        var file: URL
        var title: String
    }

    static func suggestions(
        for query: String, in project: ProjectModel, app: AppModel, excluding own: SessionTab
    ) async -> [ComposerSuggestion] {
        let store = project.navigator.store
        let root = project.root
        if !query.isEmpty { return await search(query, project: root, store: store) }

        var sources: [Source] = []
        for other in app.openProjects {
            for tab in other.sessions.claudeTabs where tab.isRunning && tab !== own {
                guard let id = tab.currentSessionID else { continue }
                let file =
                    tab.activity.transcriptPath.map { URL(fileURLWithPath: $0) }
                    ?? store.folder(forProject: other.root).appendingPathComponent(id + ".jsonl")
                sources.append(Source(sessionID: id, file: file, title: tab.title))
            }
        }
        let ownID = own.currentSessionID
        let known = Set(sources.map(\.sessionID))
        return await Task.detached(priority: .userInitiated) {
            let recent = store.sessions(forProject: root)
                .filter { $0.id != ownID && !known.contains($0.id) }
                .prefix(5)
                .map { Source(sessionID: $0.id, file: $0.file, title: $0.title) }
            return (sources + recent).compactMap(latestReply)
        }.value
    }

    /// The last turn of a session that has a written reply.
    private nonisolated static func latestReply(of source: Source) -> ComposerSuggestion? {
        guard let data = try? Data(contentsOf: source.file, options: .mappedIfSafe) else { return nil }
        let conversation = TranscriptParser.conversation(from: data, sessionID: source.sessionID)
        guard let turn = conversation.turns.last(where: { !ConversationMarkdown.reply(of: $0).isEmpty }) else {
            return nil
        }
        let reference = TurnReference(sessionID: source.sessionID, turnID: turn.id)
        let headline = turn.prompt.headline
        return ComposerSuggestion(
            id: reference.url.absoluteString, title: headline.isEmpty ? "(no prompt text)" : headline,
            detail: "Latest reply in \(source.title)",
            kind: .turn(reference, transcript: source.file, sessionTitle: source.title))
    }

    private static func search(_ query: String, project: URL, store: TranscriptStore) async -> [ComposerSuggestion] {
        guard let index = try? HistorySearchModel.index.get() else { return [] }
        _ = try? await index.update(project: project, store: store)
        let hits = (try? await index.search(query, project: project, store: store, limit: 8)) ?? []
        return hits.map { hit in
            let reference = TurnReference(sessionID: hit.sessionID, turnID: hit.turnID)
            // The index marks matches with control characters for styling; a one-line row shows plain text.
            let passage = hit.snippet.filter { $0 != "\u{2}" && $0 != "\u{3}" }
                .split(whereSeparator: \.isNewline).joined(separator: " ")
            return ComposerSuggestion(
                id: reference.url.absoluteString, title: passage, detail: hit.sessionTitle,
                kind: .turn(reference, transcript: hit.file, sessionTitle: hit.sessionTitle))
        }
    }

    /// The reference block for a chosen turn, read from its transcript. Nil when the turn is gone.
    static func text(for reference: TurnReference, transcript: URL, sessionTitle: String) async -> String? {
        await Task.detached(priority: .userInitiated) { () -> String? in
            guard let data = try? Data(contentsOf: transcript, options: .mappedIfSafe) else { return nil }
            let conversation = TranscriptParser.conversation(from: data, sessionID: reference.sessionID)
            guard let turn = conversation.turns.first(where: { $0.id == reference.turnID }) else { return nil }
            return ConversationMarkdown.reference(
                to: turn, reference, sessionTitle: sessionTitle, transcript: transcript)
        }.value
    }
}
