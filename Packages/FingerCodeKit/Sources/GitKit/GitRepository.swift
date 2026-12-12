import FingerCodeCore
import Foundation

public struct GitHead: Sendable, Equatable {
    /// Branch name, or the abbreviated commit when HEAD is detached.
    public let name: String
    public let isDetached: Bool
}

public struct GitError: Error, LocalizedError, Equatable {
    public let message: String
    public var errorDescription: String? { message }
}

/// Runs the user's own `git` with their environment, so config, hooks, signing and credentials all apply.
public struct GitClient: Sendable, Equatable {
    public let executable: URL
    public let environment: [String: String]
    /// Receives one entry per git invocation; nil records nothing.
    public let commandLog: GitCommandLog?

    public init(executable: URL, environment: [String: String], commandLog: GitCommandLog? = nil) {
        self.executable = executable
        self.commandLog = commandLog
        var environment = environment
        // Never block on a hidden credential prompt; helpers and ssh-agent still work.
        environment["GIT_TERMINAL_PROMPT"] = "0"
        // Stable, parseable output regardless of the user's locale.
        environment["LC_ALL"] = "C"
        // Read-only commands must not rewrite the index: that would retrigger our own file watcher.
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        self.environment = environment
    }

    public func run(
        _ arguments: [String], in directory: URL? = nil, timeout: Duration = .seconds(30)
    ) async throws -> ProcessResult {
        try await recorded(arguments, in: directory, status: \.status, stderr: \.stderr) {
            try await ProcessRunner.run(
                executable, arguments: arguments, environment: environment, currentDirectory: directory,
                timeout: timeout)
        }
    }

    /// Clients are equal when they run the same git with the same environment; the command log is not compared.
    public static func == (lhs: GitClient, rhs: GitClient) -> Bool {
        lhs.executable == rhs.executable && lhs.environment == rhs.environment
    }

    /// Runs git and returns stdout, throwing git's own stderr on failure.
    public func output(
        _ arguments: [String], in directory: URL, timeout: Duration = .seconds(30)
    ) async throws -> Data {
        let result = try await run(arguments, in: directory, timeout: timeout)
        guard result.succeeded else {
            throw GitError(message: result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result.stdout
    }

    /// Reads HEAD for the repository containing `directory`; nil when it is not a git work tree.
    public func head(at directory: URL) async -> GitHead? {
        func line(_ arguments: [String]) async -> String? {
            guard let data = try? await output(arguments, in: directory) else { return nil }
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        if let branch = await line(["symbolic-ref", "--quiet", "--short", "HEAD"]) {
            return GitHead(name: branch, isDetached: false)
        }
        if let commit = await line(["rev-parse", "--short", "HEAD"]) {
            return GitHead(name: commit, isDetached: true)
        }
        return nil
    }

    /// Work-tree status including ignored paths; nil when `directory` is not inside a repository.
    public func status(at directory: URL) async -> GitStatus? {
        let arguments = ["status", "--porcelain=v2", "-z", "--branch", "--untracked-files=normal", "--ignored"]
        guard let data = try? await output(arguments, in: directory) else { return nil }
        return GitStatus.parse(data)
    }

    /// Every file git would consider part of the project: tracked plus untracked-but-not-ignored.
    /// Paths are relative to `directory`. Nil when it is not a repository.
    public func listFiles(at directory: URL) async -> [String]? {
        let arguments = ["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--deduplicate"]
        guard let data = try? await output(arguments, in: directory, timeout: .seconds(120)) else { return nil }
        return data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Makes `directory` a repository (`git init`), with the initial branch of the user's own git settings.
    public func initialize(at directory: URL) async throws {
        let result = try await run(["init"], in: directory)
        guard result.succeeded else {
            throw GitError(message: result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Clones `remote` into `destination` (which must not exist yet).
    public func clone(_ remote: String, into destination: URL) async throws {
        let result = try await run(["clone", "--", remote, destination.path], timeout: .seconds(1800))
        guard result.succeeded else {
            let lines = result.stderrString.split(separator: "\n").filter { !$0.hasPrefix("Cloning into") }
            throw GitError(message: lines.joined(separator: "\n").trimmingCharacters(in: .whitespaces))
        }
    }

    /// Folder name git would pick for a remote: last path component without `.git`.
    public static func defaultFolderName(forRemote remote: String) -> String? {
        let trimmed = remote.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n\t"))
        guard let last = trimmed.split(whereSeparator: { $0 == "/" || $0 == ":" }).last else { return nil }
        let name = last.hasSuffix(".git") ? String(last.dropLast(4)) : String(last)
        return name.isEmpty ? nil : name
    }
}
