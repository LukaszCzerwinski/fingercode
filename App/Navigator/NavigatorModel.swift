import ClaudeBridge
import FingerCodeCore
import Foundation
import Observation

/// Session history of one project and the conversation being read, both built from Claude Code's
/// transcripts. Read-only: nothing here writes to those files.
@MainActor
@Observable
final class NavigatorModel {
    private(set) var history: [SessionSummary] = []
    private(set) var isLoadingHistory = false
    private(set) var hasLoadedHistory = false
    /// Whether the Claude panel shows the history list instead of the live sessions.
    var isShowingHistory = false
    /// Sessions put away in the history, and whether the list shows them.
    var archive: SessionArchive
    var showsArchived = false

    /// The session whose conversation is open, if any.
    private(set) var openSession: SessionSummary?
    /// Set while a subagent's conversation is open: the session it belongs to and where the reader was.
    var agentParent: (session: SessionSummary, turn: Turn.ID?)?
    private(set) var conversation: Conversation?
    private(set) var isLoadingConversation = false
    private(set) var loadError: String?

    /// The turn the reader is at: drives the outline highlight and previous/next.
    private(set) var currentTurnID: Turn.ID?
    /// The turn at the top of the list, bound to the list's scroll position in both directions.
    private(set) var listPosition: Turn.ID?
    @ObservationIgnored private var jumpTask: Task<Void, Never>?
    /// Whether the list keeps showing its end as the session writes: until the reader scrolls away.
    private(set) var follow = ScrollFollow()
    /// Set when the session wrote something while the reader was elsewhere in the list.
    private(set) var hasNewBelow = false
    /// Bumped to have the list moved to its very end.
    private(set) var endRequests = 0
    private(set) var expandedItems: Set<String> = []
    /// Where the reader jumped from, for back and forward.
    var jumps = JumpHistory<Turn.ID>()

    // Find in the open conversation.
    var isSearching = false
    var searchQuery = "" {
        didSet { if searchQuery != oldValue { updateSearch(jump: true) } }
    }
    var searchScope = ConversationSearch.Scope.everything {
        didSet { if searchScope != oldValue { updateSearch(jump: true) } }
    }
    /// Turns the user starred, across sessions.
    let stars = StarredTurns()
    private(set) var searchHits: [ConversationSearch.Hit] = []
    /// The hit the reader is at, as an index into `searchHits`.
    private(set) var searchHitIndex: Int?

    @ObservationIgnored let root: URL
    /// The other folders of the workspace, whose sessions the history lists too.
    @ObservationIgnored var workspaceFolders: () -> [URL] = { [] }
    @ObservationIgnored private(set) var store = TranscriptStore()
    /// Search across all sessions of the project.
    @ObservationIgnored private(set) lazy var historySearch = HistorySearchModel { [unowned self] in (root, store) }
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: TranscriptWatcher?
    @ObservationIgnored private var follower: TranscriptFollower?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?

    init(root: URL) {
        archive = SessionArchive(project: root)
        self.root = root
    }

    /// Where Claude Code keeps its data. People who set `CLAUDE_CONFIG_DIR` in their shell have their
    /// transcripts there instead of `~/.claude`.
    func useClaudeDirectory(_ directory: URL?) {
        let directory = directory ?? TranscriptStore().claudeDirectory
        guard directory != store.claudeDirectory else { return }
        store = TranscriptStore(claudeDirectory: directory)
        if hasLoadedHistory { refreshHistory() }
    }

    func refreshHistory() {
        guard !isLoadingHistory else { return }
        isLoadingHistory = true
        let store = store
        let root = root
        let folders = workspaceFolders()
        Task {
            // One history for the workspace: Claude Code keeps each folder's sessions apart, by working directory.
            let sessions = await Task.detached(priority: .userInitiated) { () -> [SessionSummary] in
                var all = store.sessions(forProject: root)
                for folder in folders {
                    all += store.sessions(forProject: folder).map { session in
                        var session = session
                        session.projectFolder = folder
                        return session
                    }
                }
                return all.sorted { $0.modifiedAt > $1.modifiedAt }
            }.value
            history = sessions
            isLoadingHistory = false
            hasLoadedHistory = true
        }
    }

    /// Opens a search hit: the session, at the turn that matched, with the match highlighted.
    func open(_ hit: SessionIndex.Hit) {
        let session =
            history.first { $0.id == hit.sessionID }
            ?? SessionSummary(id: hit.sessionID, file: hit.file, title: hit.sessionTitle, modifiedAt: Date())
        open(session, at: hit.turnID, finding: historySearch.highlightWord)
    }

    func open(_ session: SessionSummary, at turn: Turn.ID? = nil, finding: String = "") {
        agentParent = nil
        jumps = JumpHistory()
        loadTask?.cancel()
        openSession = session
        conversation = nil
        loadError = nil
        isLoadingConversation = true
        expandedItems = []
        currentTurnID = nil
        listPosition = nil
        follow = ScrollFollow()
        hasNewBelow = false
        jumpTask?.cancel()
        jumpTask = nil
        // One follower per open conversation: later reads decode only what the session has appended.
        let follower = TranscriptFollower(file: session.file, sessionID: session.id)
        self.follower = follower
        loadTask = Task {
            let result: Result<Conversation, Error>
            do { result = .success(try await follower.read()) } catch { result = .failure(error) }
            guard !Task.isCancelled, openSession?.id == session.id else { return }
            isLoadingConversation = false
            switch result {
            case .success(let loaded):
                conversation = loaded
                // The list opens at the end and reports which turn that is, unless a turn was asked for.
                currentTurnID = nil
                if let turn, loaded.turns.contains(where: { $0.id == turn }) { go(to: turn) }
                if !finding.isEmpty {
                    isSearching = true
                    searchQuery = finding
                    updateSearch(jump: false)
                    searchHitIndex = searchHits.firstIndex { $0.turnID == turn }
                }
            case .failure(let error):
                // A session that has not been given a prompt yet has no transcript; that is not an error.
                if FileManager.default.fileExists(atPath: session.file.path) {
                    loadError = error.localizedDescription
                } else {
                    conversation = Conversation(sessionID: session.id)
                }
            }
        }
        // A session that is still running keeps writing to its transcript: follow it.
        watcher = TranscriptWatcher(file: session.file) { [weak self] in self?.transcriptChanged() }
    }

    /// Opens the conversation of a session tab, which may be running.
    func open(sessionID: String, transcriptPath: String?, title: String) {
        let file =
            transcriptPath.map { URL(fileURLWithPath: $0) }
            ?? store.folder(forProject: root).appendingPathComponent(sessionID + ".jsonl")
        if openSession?.id == sessionID, openSession?.file == file { return }
        open(SessionSummary(id: sessionID, file: file, title: title, modifiedAt: Date()))
    }

    /// Re-reads the open conversation, a moment after the last write so a burst of entries costs one
    /// read. Turn ids are stable, so the reader's place and expanded rows are kept.
    private func transcriptChanged() {
        guard reloadTask == nil, let session = openSession, let follower else { return }
        reloadTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            let result = try? await follower.read()
            reloadTask = nil
            guard !Task.isCancelled, openSession?.id == session.id, let result, result != conversation else {
                return
            }
            loadError = nil
            conversation = result
            if follow.isFollowing { holdEnd() } else { hasNewBelow = true }
            updateSearch(jump: false)
        }
    }

    // MARK: Find

    /// The text to highlight, empty when not searching.
    var highlightedText: String { isSearching ? searchQuery.trimmingCharacters(in: .whitespaces) : "" }

    func beginSearch() {
        isSearching = true
        updateSearch(jump: false)
    }

    func endSearch() {
        isSearching = false
        searchHits = []
        searchHitIndex = nil
    }

    /// Moves to the next or previous turn with a match, wrapping round.
    func stepSearch(by offset: Int) {
        guard !searchHits.isEmpty else { return }
        let count = searchHits.count
        let next = ((searchHitIndex ?? (offset > 0 ? -1 : count)) + offset + count) % count
        searchHitIndex = next
        revealMatches(in: searchHits[next].turnID)
        go(to: searchHits[next].turnID)
    }

    /// Opens the collapsed rows of a turn that hold a match, so stepping to it shows the match.
    private func revealMatches(in turnID: Turn.ID) {
        guard let turn = conversation?.turns.first(where: { $0.id == turnID }) else { return }
        expandedItems.formUnion(ConversationSearch.rowsToExpand(for: searchQuery, in: turn, scope: searchScope))
    }

    private func updateSearch(jump: Bool) {
        guard isSearching, let conversation else { return }
        let previous = searchHitIndex.flatMap { searchHits.indices.contains($0) ? searchHits[$0].turnID : nil }
        searchHits = ConversationSearch.hits(for: searchQuery, in: conversation, scope: searchScope)
        if jump {
            // Typing goes to the nearest match at or after where the reader is.
            let turns = conversation.turns
            let here = turns.firstIndex { $0.id == currentTurnID } ?? 0
            let position = { (hit: ConversationSearch.Hit) in turns.firstIndex { $0.id == hit.turnID } ?? 0 }
            searchHitIndex = searchHits.firstIndex { position($0) >= here } ?? (searchHits.isEmpty ? nil : 0)
            if let index = searchHitIndex {
                revealMatches(in: searchHits[index].turnID)
                go(to: searchHits[index].turnID)
            }
        } else {
            searchHitIndex = searchHits.firstIndex { $0.turnID == previous }
        }
    }

    func close() {
        agentParent = nil
        endSearch()
        watcher = nil
        reloadTask?.cancel()
        reloadTask = nil
        loadTask?.cancel()
        openSession = nil
        conversation = nil
        loadError = nil
        isLoadingConversation = false
    }

    // MARK: Moving around

    /// Jumps to a turn. The jump is checked against what the list reports and asked for again: a list
    /// that is not on screen yet, or whose rows are still being laid out, does not move the first time.
    func go(to turn: Turn.ID, recording: Bool = true) {
        if recording { jumps.willJump(from: currentTurnID ?? conversation?.turns.last?.id, to: turn) }
        jumpTask?.cancel()
        if follow.isFollowing { follow.release() }
        currentTurnID = turn
        listPosition = turn
        jumpTask = Task {
            for attempt in 0..<4 {
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                // Asked once more whatever the list says: a list that was not on screen yet (a reference
                // opening its conversation) or already held this turn as its position never moved.
                if attempt > 0, listPosition == turn { break }
                listPosition = nil
                try? await Task.sleep(for: .milliseconds(20))
                guard !Task.isCancelled else { return }
                listPosition = turn
            }
            jumpTask = nil
        }
    }

    /// The list scrolled: by hand, or settling after a jump.
    func listReported(_ turn: Turn.ID?) {
        listPosition = turn
        // While a jump is settling, the target stays current; at the end, the last turn does.
        if jumpTask == nil, !follow.isFollowing, let turn { currentTurnID = turn }
    }

    /// A list that follows its end is at its last turn, however much of the turn before still shows
    /// above it. (The list reports the turn at its top, and only when it is scrolled by hand.)
    private func holdEnd() {
        guard follow.isFollowing, jumpTask == nil, let last = conversation?.turns.last?.id else { return }
        if currentTurnID != last { currentTurnID = last }
    }

    /// Moves to the previous or next prompt. Stops at the ends.
    func step(by offset: Int) {
        guard let turns = conversation?.turns, !turns.isEmpty else { return }
        // Before the list has reported a position it is showing the end.
        let index = turns.firstIndex { $0.id == currentTurnID } ?? turns.count - 1
        go(to: turns[min(max(index + offset, 0), turns.count - 1)].id)
    }

    func goToStart() { if let first = conversation?.turns.first { go(to: first.id) } }

    /// Goes to the very end of the list and stays there as the session writes on.
    func goToEnd() {
        if let last = conversation?.turns.last { jumps.willJump(from: currentTurnID ?? last.id, to: last.id) }
        jumpTask?.cancel()
        jumpTask = nil
        follow.follow()
        listPosition = nil
        hasNewBelow = false
        holdEnd()
        endRequests += 1
    }

    /// The list's geometry changed: it was scrolled, or its content or its room did. Returns whether the
    /// list should now be moved to its end.
    func listScrolled(from old: ScrollFollow.Metrics, to new: ScrollFollow.Metrics, userIsScrolling: Bool) -> Bool {
        var next = follow
        let moves = next.update(from: old, to: new, userIsScrolling: userIsScrolling)
        if next != follow {
            follow = next
            // A followed list is held by no turn, so the turn it was held at before is forgotten. Kept,
            // it would become the list's position again the moment the reader scrolls away from the end.
            if next.isFollowing, jumpTask == nil { listPosition = nil }
        }
        if follow.isFollowing, hasNewBelow { hasNewBelow = false }
        holdEnd()
        // A jump that is still settling is not pulled away from its turn.
        return moves && jumpTask == nil
    }

    func isExpanded(_ id: String) -> Bool { expandedItems.contains(id) }

    func toggle(_ id: String) {
        if !expandedItems.insert(id).inserted { expandedItems.remove(id) }
    }
}
