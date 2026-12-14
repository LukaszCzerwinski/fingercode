import Foundation

/// A Claude Code session as the Navigator shows it: a list of turns built from the session's transcript.
/// The transcript format is internal to Claude Code and changes between versions, so everything here is
/// what we could recognise; the rest is counted in `unrecognisedEntryCount`, never dropped silently.
public struct Conversation: Sendable, Equatable {
    public var sessionID: String
    public var title: String?
    public var projectDirectory: String?
    public var gitBranch: String?
    public var cliVersion: String?
    public var turns: [Turn]
    /// Entries of a type or shape this version of the reader does not know.
    public var unrecognisedEntryCount: Int
    /// Prompts typed while Claude worked that wait in Claude Code's own queue, oldest first. Only a
    /// running session has any: the queue is the process's, and what a process that died left in the
    /// record is not waiting for anything.
    public var queuedPrompts: [QueuedPrompt] = []

    /// How full the context window is now: the last response's reading against the model's window.
    public var contextUsage: ContextUsage? {
        guard let last = turns.last(where: { $0.contextTokens != nil }), let used = last.contextTokens else {
            return nil
        }
        let largest = turns.compactMap(\.contextTokens).max() ?? used
        return ContextUsage(
            usedTokens: used, windowTokens: ContextWindow.size(model: last.model, largestRequest: largest))
    }

    public init(
        sessionID: String, title: String? = nil, projectDirectory: String? = nil, gitBranch: String? = nil,
        cliVersion: String? = nil, turns: [Turn] = [], unrecognisedEntryCount: Int = 0
    ) {
        self.sessionID = sessionID
        self.title = title
        self.projectDirectory = projectDirectory
        self.gitBranch = gitBranch
        self.cliVersion = cliVersion
        self.turns = turns
        self.unrecognisedEntryCount = unrecognisedEntryCount
    }
}

/// One prompt and everything Claude did in response.
public struct Turn: Identifiable, Sendable, Equatable {
    /// The uuid of the prompt entry.
    public var id: String
    public var prompt: Prompt
    public var items: [TurnItem]
    public var startedAt: Date?
    public var durationMilliseconds: Int?
    public var model: String?
    public var wasInterrupted: Bool
    /// Tokens in the context window at the turn's last response; nil when the transcript recorded none.
    public var contextTokens: Int?
    /// Tokens Claude wrote during the turn, over all of its responses.
    public var outputTokens = 0

    public init(
        id: String, prompt: Prompt, items: [TurnItem] = [], startedAt: Date? = nil,
        durationMilliseconds: Int? = nil, model: String? = nil, wasInterrupted: Bool = false
    ) {
        self.id = id
        self.prompt = prompt
        self.items = items
        self.startedAt = startedAt
        self.durationMilliseconds = durationMilliseconds
        self.model = model
        self.wasInterrupted = wasInterrupted
    }

    /// Files this turn edited, in first-edit order, without duplicates.
    public var editedFiles: [String] {
        var seen = Set<String>()
        return items.compactMap { item -> String? in
            guard case .tool(let call) = item, let path = call.fileEdit?.path, seen.insert(path).inserted else {
                return nil
            }
            return path
        }
    }

    /// What the turn ended with: the text written after its last tool call. Nil when it ended on a tool
    /// call or wrote nothing.
    public var finalReply: String? {
        var texts: [String] = []
        for item in items.reversed() {
            if case .text(_, let markdown) = item { texts.insert(markdown, at: 0) }
            if case .tool = item { break }
        }
        return texts.isEmpty ? nil : texts.joined(separator: "\n\n")
    }
}

public struct Prompt: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Typed by the user (or sent from the composer).
        case typed
        /// A slash command, for example `/compact`.
        case command(name: String, arguments: String)
        /// `!` shell input.
        case shell
        /// The summary Claude Code inserts after compacting the context.
        case compactionSummary
        /// Not written by the user: a background-task report, a scheduled prompt, an automatic continuation.
        case automatic(source: String)
    }

    public var kind: Kind
    /// The text to show. For commands, the command line as typed.
    public var text: String
    public var imageCount: Int

    public init(kind: Kind = .typed, text: String, imageCount: Int = 0) {
        self.kind = kind
        self.text = text
        self.imageCount = imageCount
    }

    /// One line for the outline: the first non-empty line, trimmed.
    public var headline: String {
        let line = text.split(whereSeparator: \.isNewline).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return line.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }
}

public enum TurnItem: Identifiable, Sendable, Equatable {
    /// Assistant text, as Markdown.
    case text(id: String, markdown: String)
    case thinking(id: String, text: String)
    case tool(ToolCall)
    case marker(Marker)

    public var id: String {
        switch self {
        case .text(let id, _), .thinking(let id, _): id
        case .tool(let call): call.id
        case .marker(let marker): marker.id
        }
    }
}

public struct ToolCall: Identifiable, Sendable, Equatable {
    /// The tool-use id (`toolu_…`).
    public var id: String
    public var name: String
    /// What the call is about, for the collapsed one-line view: a file path, a command, a pattern, a URL.
    public var target: String
    /// The call's input as pretty-printed JSON.
    public var input: String
    public var result: ToolResult?
    /// Set for file-editing tools when the transcript carries the change.
    public var fileEdit: FileEdit?
    /// Set when the call started a subagent whose transcript can be opened.
    public var subagentID: String?

    public init(
        id: String, name: String, target: String = "", input: String = "", result: ToolResult? = nil,
        fileEdit: FileEdit? = nil, subagentID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.target = target
        self.input = input
        self.result = result
        self.fileEdit = fileEdit
        self.subagentID = subagentID
    }
}

public struct ToolResult: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable { case success, error, denied, interrupted }

    public var outcome: Outcome
    /// The result as text. Long results are cut to `TranscriptParser.resultTextLimit` characters.
    public var text: String
    public var isTruncated: Bool

    public init(outcome: Outcome = .success, text: String, isTruncated: Bool = false) {
        self.outcome = outcome
        self.text = text
        self.isTruncated = isTruncated
    }
}

public struct FileEdit: Sendable, Equatable {
    public struct Hunk: Sendable, Equatable {
        public var oldStart: Int
        public var newStart: Int
        /// Unified-diff lines, each starting with " ", "+" or "-".
        public var lines: [String]

        public init(oldStart: Int, newStart: Int, lines: [String]) {
            self.oldStart = oldStart
            self.newStart = newStart
            self.lines = lines
        }
    }

    public var path: String
    public var isNewFile: Bool
    public var addedLines: Int
    public var removedLines: Int
    public var hunks: [Hunk]

    public init(path: String, isNewFile: Bool = false, addedLines: Int = 0, removedLines: Int = 0, hunks: [Hunk] = []) {
        self.path = path
        self.isNewFile = isNewFile
        self.addedLines = addedLines
        self.removedLines = removedLines
        self.hunks = hunks
    }
}

/// Something that happened in a turn that is not text or a tool call.
public struct Marker: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// The context was compacted. `trigger` is "auto" or "manual" when known.
        case compaction(trigger: String?, tokensBefore: Int?)
        case interrupted
        /// The API reported an error; `message` is what Claude Code showed.
        case apiError(message: String)
        case modelChanged(to: String)
        /// Output of a local slash command or `!` shell input.
        case commandOutput(text: String)
        /// A notice Claude Code showed ("while you were away", informational).
        case notice(text: String)
    }

    public var id: String
    public var kind: Kind

    public init(id: String, kind: Kind) {
        self.id = id
        self.kind = kind
    }
}

/// What the history list needs to know about a session, read without building the whole conversation.
public struct SessionSummary: Identifiable, Sendable, Equatable {
    /// The session id (the transcript's file name).
    public var id: String
    public var file: URL
    /// Custom title, else generated title, else the first typed prompt.
    public var title: String
    public var startedAt: Date?
    public var modifiedAt: Date
    public var promptCount: Int
    public var gitBranch: String?
    public var cliVersion: String?
    /// The project folder the session ran in, when a list mixes the sessions of several folders (a
    /// workspace); nil when it is the folder the list belongs to.
    public var projectFolder: URL?

    public init(
        id: String, file: URL, title: String, startedAt: Date? = nil, modifiedAt: Date, promptCount: Int = 0,
        gitBranch: String? = nil, cliVersion: String? = nil, projectFolder: URL? = nil
    ) {
        self.projectFolder = projectFolder
        self.id = id
        self.file = file
        self.title = title
        self.startedAt = startedAt
        self.modifiedAt = modifiedAt
        self.promptCount = promptCount
        self.gitBranch = gitBranch
        self.cliVersion = cliVersion
    }
}

/// A prompt waiting in Claude Code's own queue: typed while it worked, delivered when the running tool
/// calls finish.
public struct QueuedPrompt: Identifiable, Sendable, Equatable {
    public var id: String
    public var text: String
    public var queuedAt: Date?
    /// Queued by Claude Code itself, not typed.
    public var isAutomatic: Bool

    public init(id: String, text: String, queuedAt: Date? = nil, isAutomatic: Bool = false) {
        self.id = id
        self.text = text
        self.queuedAt = queuedAt
        self.isAutomatic = isAutomatic
    }
}
