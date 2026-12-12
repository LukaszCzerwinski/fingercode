import Foundation
import Observation
import SearchKit

/// What the sidebar shows, and the project search that lives in it.
@MainActor
@Observable
final class SidebarModel {
    enum Mode: String { case files, changes, search }

    var mode = Mode.files
    let search = ProjectSearchModel()
    /// Bumped to move the keyboard into the search field.
    private(set) var searchFocusRequests = 0

    func showSearch() {
        mode = .search
        searchFocusRequests += 1
    }
}

/// Search and replace across the project's files.
@MainActor
@Observable
final class ProjectSearchModel {
    var text = ""
    var replacement = ""
    var isRegex = false
    var isCaseSensitive = false
    var matchesWholeWords = false
    var include = ""
    var exclude = ""
    var showsOptions = false

    private(set) var files: [ProjectSearchFile] = []
    private(set) var matchCount = 0
    private(set) var isSearching = false
    private(set) var problem: String?
    private(set) var notice: String?
    /// Results stop here; the status line says so.
    static let matchLimit = 20_000
    @ObservationIgnored private var task: Task<Void, Never>?

    var query: ProjectSearchQuery {
        ProjectSearchQuery(
            text: text, isRegex: isRegex, isCaseSensitive: isCaseSensitive, matchesWholeWords: matchesWholeWords,
            include: ProjectSearchQuery.patterns(include), exclude: ProjectSearchQuery.patterns(exclude))
    }

    var status: String {
        if let problem { return problem }
        if text.isEmpty { return "Type to search the project's files." }
        if matchCount == 0 { return isSearching ? "Searching…" : "No matches." }
        let capped = matchCount >= Self.matchLimit ? " (stopped at the limit)" : ""
        return "\(matchCount.formatted()) match\(matchCount == 1 ? "" : "es") in \(files.count.formatted()) "
            + "file\(files.count == 1 ? "" : "s")\(capped)" + (isSearching ? "…" : "")
    }

    /// Starts the search again after a short pause, so typing does not start one per letter.
    func schedule(in project: ProjectModel, immediately: Bool = false) {
        task?.cancel()
        notice = nil
        let query = query
        guard !query.text.isEmpty else {
            clear()
            return
        }
        task = Task {
            if !immediately { try? await Task.sleep(for: .milliseconds(220)) }
            guard !Task.isCancelled else { return }
            await run(query, in: project)
        }
    }

    private func clear() {
        files = []
        matchCount = 0
        isSearching = false
        problem = nil
    }

    private func run(_ query: ProjectSearchQuery, in project: ProjectModel) async {
        let stream: AsyncStream<ProjectSearchFile>
        do {
            let paths = await project.index.paths
            stream = try ProjectSearch.results(
                for: query, in: project.root, paths: paths, matchLimit: Self.matchLimit)
        } catch {
            clear()
            problem = "Not a valid pattern: \(error.localizedDescription)"
            return
        }
        clear()
        isSearching = true
        var pending: [ProjectSearchFile] = []
        var lastFlush = ContinuousClock.now
        for await file in stream {
            if Task.isCancelled { return }
            pending.append(file)
            // Results are shown in batches: one view update per file would cost more than the search.
            if ContinuousClock.now - lastFlush > .milliseconds(80) {
                add(pending)
                pending = []
                lastFlush = .now
            }
        }
        guard !Task.isCancelled else { return }
        add(pending)
        isSearching = false
    }

    private func add(_ found: [ProjectSearchFile]) {
        guard !found.isEmpty else { return }
        files = (files + found).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        matchCount += found.reduce(0) { $0 + $1.matches.count }
    }

    /// Replaces every match in every listed file on disk. Files with unsaved edits are left alone and
    /// counted, so nothing typed is lost.
    func replaceAll(in project: ProjectModel) async {
        let query = query
        let template = replacement
        let targets = files.map(\.path)
        let unsaved = Set(project.openDocuments.filter(\.isDirty).map(\.url.path))
        let root = project.root
        let outcome = await Task.detached(priority: .userInitiated) { () -> (changed: Int, skipped: Int, failed: Int) in
            var result = (changed: 0, skipped: 0, failed: 0)
            for path in targets {
                let url = root.appendingPathComponent(path)
                if unsaved.contains(url.path) {
                    result.skipped += 1
                    continue
                }
                do {
                    let old = try String(contentsOf: url, encoding: .utf8)
                    let new = try ProjectSearch.replacing(query, with: template, in: old)
                    if new != old {
                        try new.write(to: url, atomically: true, encoding: .utf8)
                        result.changed += 1
                    }
                } catch {
                    result.failed += 1
                }
            }
            return result
        }.value
        schedule(in: project, immediately: true)
        var parts = ["Replaced in \(outcome.changed) file\(outcome.changed == 1 ? "" : "s")."]
        if outcome.skipped > 0 { parts.append("\(outcome.skipped) with unsaved edits left alone.") }
        if outcome.failed > 0 { parts.append("\(outcome.failed) could not be written.") }
        notice = parts.joined(separator: " ")
    }
}
