import Foundation
import os

/// A bounded, thread-safe record of git invocations, meant to back a "Git output" panel.
///
/// Hand one to `GitClient.init(executable:environment:commandLog:)`; every command that client runs is appended.
/// Only arguments, timing, exit status and stderr are kept: stdout and anything fed to stdin are not.
public final class GitCommandLog: Sendable {
    public struct Entry: Sendable, Equatable, Identifiable {
        /// Sequence number, increasing by one per recorded command for the lifetime of the log.
        public let id: Int
        /// Arguments after the executable, e.g. `["status", "--porcelain=v2"]`.
        public let arguments: [String]
        public let directory: URL?
        public let startedAt: Date
        public let duration: Duration
        /// Exit status; nil when git could not be launched or was stopped by the timeout.
        public let status: Int32?
        /// What git wrote to stderr, trimmed and capped at `GitCommandLog.maximumStderrLength` characters.
        public let stderr: String

        public var succeeded: Bool { status == 0 }
    }

    /// Longer stderr output is cut to this many characters.
    public static let maximumStderrLength = 16_384

    /// The number of most recent entries kept.
    public let capacity: Int

    private struct State {
        var entries: [Entry] = []
        var nextID = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init(capacity: Int = 500) {
        self.capacity = max(1, capacity)
    }

    /// The recorded commands, oldest first.
    public var entries: [Entry] { state.withLock { $0.entries } }

    public func clear() {
        state.withLock { $0.entries.removeAll() }
    }

    func record(
        arguments: [String], directory: URL?, startedAt: Date, duration: Duration, status: Int32?, stderr: String
    ) {
        let text = String(stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maximumStderrLength))
        let capacity = capacity
        state.withLock { state in
            let entry = Entry(
                id: state.nextID, arguments: arguments, directory: directory, startedAt: startedAt,
                duration: duration, status: status, stderr: text)
            state.nextID += 1
            state.entries.append(entry)
            if state.entries.count > capacity {
                state.entries.removeFirst(state.entries.count - capacity)
            }
        }
    }
}
