import Foundation

/// The files a session's tools have in hand right now, read from its tool events, so the file tree and
/// the editor tabs can show where an agent is working.
public struct AgentFileActivity: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case reading, writing
    }

    struct Entry: Sendable, Equatable {
        var kind: Kind
        /// The tool calls that still hold the file.
        var calls: Set<String>
        /// Once no call holds it: shown until then, so an edit that takes a blink is still seen.
        var shownUntil: Date?
    }

    /// How long a file stays marked after its last tool call ended.
    public static let linger: TimeInterval = 1.6

    private static let tools: [String: Kind] = [
        "Read": .reading, "Edit": .writing, "MultiEdit": .writing, "Write": .writing, "NotebookEdit": .writing,
    ]

    private(set) var entries: [String: Entry] = [:]

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    /// Absolute paths, each with what is being done to it. Writing wins over reading.
    public var files: [String: Kind] { entries.mapValues(\.kind) }

    /// Takes a tool event in. Returns true when a file now waits to be cleared by `expire`.
    @discardableResult
    public mutating func apply(_ event: HookEvent, now: Date = Date()) -> Bool {
        switch event.name {
        case "PreToolUse":
            guard let path = event.filePath, let kind = event.toolName.flatMap({ Self.tools[$0] }) else { return false }
            var entry = entries[path] ?? Entry(kind: kind, calls: [], shownUntil: nil)
            if kind == .writing { entry.kind = .writing }
            entry.calls.insert(event.toolUseID ?? path)
            entry.shownUntil = nil
            entries[path] = entry
            return false
        case "PostToolUse", "PostToolUseFailure":
            guard let path = event.filePath, var entry = entries[path] else { return false }
            entry.calls.remove(event.toolUseID ?? path)
            if entry.calls.isEmpty { entry.shownUntil = now.addingTimeInterval(Self.linger) }
            entries[path] = entry
            return entry.calls.isEmpty
        case "Stop", "StopFailure",
            "SessionEnd" where event.isMainConversation:
            entries.removeAll()
            return false
        default:
            return false
        }
    }

    /// Drops the files whose time is up.
    public mutating func expire(now: Date = Date()) {
        entries = entries.filter { $0.value.shownUntil.map { $0 > now } ?? true }
    }

    public mutating func clear() {
        entries.removeAll()
    }
}
