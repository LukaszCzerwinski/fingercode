import ClaudeBridge
import EditorKit
import FingerCodeCore
import Foundation
import LanguageServerKit
import Observation

/// Language servers of one project window: one process per language that has an installed server, kept
/// in step with the open documents, and the problems they report.
@MainActor
@Observable
final class LanguageServices {
    /// A problem with the file it is in.
    struct Problem: Identifiable {
        let url: URL
        let diagnostic: Diagnostic
        var id: UUID { diagnostic.id }
    }

    private(set) var diagnostics: [URL: [Diagnostic]] = [:]
    /// Names of the servers running now, for the status bar.
    private(set) var runningServers: [String] = []
    /// Non-nil while the user is asked for a symbol's new name.
    var renameDraft: RenameDraft?

    @ObservationIgnored private weak var project: ProjectModel?
    @ObservationIgnored private var servers: [String: LanguageServer] = [:]
    /// Languages with no installed server, or whose server kept failing: not tried again in this window.
    @ObservationIgnored private var unavailable: Set<String> = []
    @ObservationIgnored private var failures: [String: Int] = [:]
    /// What each server has been told about each document.
    @ObservationIgnored private var sent: [URL: Sent] = [:]
    @ObservationIgnored private var pending: Task<Void, Never>?

    private struct Sent {
        var serverKey: String
        var version: Int
        var wasDirty: Bool
    }

    /// Starts following the project's open documents.
    func follow(_ project: ProjectModel) {
        self.project = project
        observe()
    }

    /// Stops every server. Called when the window closes.
    func shutdown() {
        pending?.cancel()
        servers.values.forEach { $0.stop() }
        servers = [:]
        sent = [:]
        runningServers = []
    }

    // MARK: What the editor shows

    func problems(in url: URL) -> [EditorProblem] {
        (diagnostics[url.standardizedFileURL] ?? []).map { diagnostic in
            let mark: LineMark =
                switch diagnostic.severity {
                case .error: .error
                case .warning: .warning
                case .information, .hint: .note
                }
            return EditorProblem(
                startLine: diagnostic.start.line, startCharacter: diagnostic.start.character,
                endLine: diagnostic.end.line, endCharacter: diagnostic.end.character, mark: mark,
                message: diagnostic.message)
        }
    }

    /// The worst problem on a line (1-based), for the status bar.
    func problem(in url: URL, line: Int) -> Diagnostic? {
        (diagnostics[url.standardizedFileURL] ?? []).filter { $0.start.line == line - 1 }
            .min { $0.severity < $1.severity }
    }

    /// Errors and warnings of every file, errors first, then by file and line.
    var problems: [Problem] {
        diagnostics.flatMap { url, list in list.map { Problem(url: url, diagnostic: $0) } }
            .filter { $0.diagnostic.severity <= .warning }
            .sorted {
                ($0.diagnostic.severity, $0.url.path, $0.diagnostic.start.line)
                    < ($1.diagnostic.severity, $1.url.path, $1.diagnostic.start.line)
            }
    }

    var errorCount: Int { diagnostics.values.joined().count { $0.severity == .error } }
    var warningCount: Int { diagnostics.values.joined().count { $0.severity == .warning } }

    /// Diagnostics as the JSON text of Claude Code's IDE protocol; `uri` limits them to one file.
    func protocolJSON(for uri: String?) -> String {
        var entries: [[String: Any]] = []
        let wanted = uri.flatMap { $0.hasPrefix("file:") ? URL(string: $0) : URL(fileURLWithPath: $0) }?
            .standardizedFileURL
        for (url, list) in diagnostics where wanted == nil || wanted == url {
            if list.isEmpty && wanted == nil { continue }
            entries.append(["uri": url.absoluteString, "diagnostics": list.map(Self.protocolEntry)])
        }
        if let wanted, entries.isEmpty { entries = [["uri": wanted.absoluteString, "diagnostics": [Any]()]] }
        let data = try? JSONSerialization.data(withJSONObject: entries, options: [.prettyPrinted, .sortedKeys])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    private static func protocolEntry(_ diagnostic: Diagnostic) -> [String: Any] {
        var entry: [String: Any] = [
            "message": diagnostic.message, "severity": diagnostic.severity.protocolName,
            "range": [
                "start": ["line": diagnostic.start.line, "character": diagnostic.start.character],
                "end": ["line": diagnostic.end.line, "character": diagnostic.end.character],
            ],
        ]
        if let source = diagnostic.source { entry["source"] = source }
        if let code = diagnostic.code { entry["code"] = code }
        return entry
    }

    /// The document's language server once it has the text as it is now, and the place of `range` in it.
    private func server(at range: NSRange, in document: EditorDocument) -> (LanguageServer, URL, IDESelection)? {
        pending?.cancel()
        reconcile()
        let url = document.standardizedURL
        guard let key = sent[url]?.serverKey, let server = servers[key] else { return nil }
        return (server, url, IDESelection(filePath: url.path, text: document.text, range: range))
    }

    /// Where the symbol at the document's cursor is defined, asked of the document's language server.
    func definition(at range: NSRange, in document: EditorDocument) async -> LanguageServer.Location? {
        guard let (server, url, place) = server(at: range, in: document) else { return nil }
        return await server.definition(of: url, line: place.startLine, character: place.startCharacter)
    }

    /// What the language server says about the symbol at the document's cursor.
    func hover(at range: NSRange, in document: EditorDocument) async -> String? {
        guard let (server, url, place) = server(at: range, in: document) else { return nil }
        return await server.hover(in: url, line: place.startLine, character: place.startCharacter)
    }

    /// What can be written at the document's cursor.
    func completions(at range: NSRange, in document: EditorDocument) async -> [EditorCompletion] {
        guard let (server, url, place) = server(at: range, in: document) else { return [] }
        return await server.completions(in: url, line: place.startLine, character: place.startCharacter)
            .map { EditorCompletion(label: $0.label, detail: $0.detail, insertText: $0.insertText) }
    }

    /// The edits, per file, that rename the symbol at the document's cursor; nil when the server has none.
    func rename(at range: NSRange, in document: EditorDocument, to name: String) async -> [URL: [TextEdit]]? {
        guard let (server, url, place) = server(at: range, in: document), server.canRename else { return nil }
        return await server.rename(in: url, line: place.startLine, character: place.startCharacter, to: name)
    }

    /// The edits that format the document as its language server would; nil when the server cannot.
    func formatting(of document: EditorDocument) async -> [TextEdit]? {
        guard let (server, url, _) = server(at: document.selection, in: document), server.canFormat else { return nil }
        // Tabs if the file already indents with them, otherwise four spaces.
        let usesTabs = document.text.split(separator: "\n").contains { $0.hasPrefix("\t") }
        return await server.formatting(of: url, tabSize: 4, insertSpaces: !usesTabs)
    }

    /// Whether a language server is running for the document.
    func hasServer(for document: EditorDocument) -> Bool { sent[document.standardizedURL] != nil }

    // MARK: Following documents

    /// Runs `reconcile` shortly after any open document changes, and watches again.
    private func observe() {
        withObservationTracking {
            _ = project?.settings
            for document in project?.openDocuments ?? [] {
                _ = document.contentVersion
                _ = document.isDirty
            }
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.pending?.cancel()
                self.pending = Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled else { return }
                    self.reconcile()
                }
                self.observe()
            }
        }
    }

    /// Tells the servers what changed since last time: documents opened, edited, saved and closed.
    private func reconcile() {
        guard let project, project.settings.usesLanguageServers ?? Preferences.usesLanguageServers else {
            if !servers.isEmpty { shutdown() }
            if !diagnostics.isEmpty { diagnostics = [:] }
            return
        }
        var open: Set<URL> = []
        for document in project.openDocuments where document.file != nil && !document.isLimited {
            let url = document.standardizedURL
            let key = LanguageServerCommand.serverKey(for: document.language.id)
            guard let server = server(for: key, languageID: document.language.id, in: project) else { continue }
            open.insert(url)
            if var known = sent[url], known.serverKey == key {
                if known.version != document.contentVersion { server.change(url, text: document.text) }
                if known.wasDirty && !document.isDirty { server.save(url) }
                known.version = document.contentVersion
                known.wasDirty = document.isDirty
                sent[url] = known
            } else {
                server.open(
                    url, languageID: LanguageServerCommand.protocolLanguageID(for: document.language.id),
                    text: document.text)
                sent[url] = Sent(serverKey: key, version: document.contentVersion, wasDirty: document.isDirty)
            }
        }
        for (url, known) in sent where !open.contains(url) {
            servers[known.serverKey]?.close(url)
            sent[url] = nil
            diagnostics[url] = nil
        }
    }

    private func server(for key: String, languageID: String, in project: ProjectModel) -> LanguageServer? {
        if let server = servers[key] { return server }
        guard !unavailable.contains(key) else { return nil }
        let environment = project.app.environment?.variables ?? ProcessInfo.processInfo.environment
        guard let command = LanguageServerCommand.find(for: languageID, path: environment["PATH"] ?? "/usr/bin:/bin")
        else {
            unavailable.insert(key)
            return nil
        }
        let server = LanguageServer(
            command: command, rootURL: project.root, environment: environment,
            onDiagnostics: { [weak self] url, list in Task { @MainActor in self?.received(list, for: url) } },
            onExit: { [weak self] in Task { @MainActor in self?.serverExited(key) } })
        do {
            try server.start()
        } catch {
            Log.app.error("Language server \(command.name, privacy: .public) did not start")
            unavailable.insert(key)
            return nil
        }
        servers[key] = server
        runningServers = servers.values.map(\.command.name).sorted()
        return server
    }

    private func received(_ list: [Diagnostic], for url: URL) {
        // Only for documents that are open: a server also reports on files it reads by itself.
        guard sent[url] != nil, diagnostics[url] != list else { return }
        diagnostics[url] = list
    }

    /// A server that ended by itself is started again with the next change, a few times at most.
    private func serverExited(_ key: String) {
        guard servers.removeValue(forKey: key) != nil else { return }
        runningServers = servers.values.map(\.command.name).sorted()
        for (url, known) in sent where known.serverKey == key {
            sent[url] = nil
            diagnostics[url] = nil
        }
        failures[key, default: 0] += 1
        if failures[key, default: 0] >= 3 { unavailable.insert(key) }
    }
}
