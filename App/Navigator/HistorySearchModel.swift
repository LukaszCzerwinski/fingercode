import ClaudeBridge
import Foundation
import Observation

/// Search across every saved session of a project, backed by FingerCode's own full-text index.
@MainActor
@Observable
final class HistorySearchModel {
    var query = "" {
        didSet { if query != oldValue { schedule() } }
    }
    private(set) var hits: [SessionIndex.Hit] = []
    private(set) var isWorking = false
    private(set) var failure: String?
    /// The query the hits belong to.
    private(set) var answeredQuery = ""

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored var context: () -> (project: URL, store: TranscriptStore)

    init(context: @escaping () -> (project: URL, store: TranscriptStore)) {
        self.context = context
    }

    var isActive: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var sessionCount: Int { Set(hits.map(\.sessionID)).count }

    /// The index, shared by all windows. One file for all projects, in a folder only the user can read.
    static let index: Result<SessionIndex, Error> = Result {
        let folder = URL.applicationSupportDirectory.appendingPathComponent("FingerCode/index", isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try SessionIndex(file: folder.appendingPathComponent("sessions.sqlite"))
    }

    /// Searches a moment after the last keystroke. The index first catches up with the transcripts,
    /// which the first time means reading all of them.
    private func schedule() {
        task?.cancel()
        let text = query
        guard isActive else {
            hits = []
            answeredQuery = ""
            isWorking = false
            failure = nil
            return
        }
        isWorking = true
        let (project, store) = context()
        task = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            do {
                let index = try Self.index.get()
                try await index.update(project: project, store: store)
                let found = try await index.search(text, project: project, store: store)
                guard !Task.isCancelled else { return }
                hits = found
                failure = nil
            } catch {
                guard !Task.isCancelled else { return }
                hits = []
                failure = "The search index could not be used: \(error.localizedDescription)"
            }
            answeredQuery = text
            isWorking = false
        }
    }

    /// The word of the query to highlight once a hit is opened: the find bar matches one phrase.
    var highlightWord: String {
        let words: [Substring] = query.split { !($0.isLetter || $0.isNumber || $0 == "_") }
        return words.max { $0.count < $1.count }.map(String.init) ?? ""
    }
}
