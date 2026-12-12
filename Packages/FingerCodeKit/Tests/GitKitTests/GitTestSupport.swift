import Foundation
import Testing

@testable import GitKit

/// A throwaway repository in its own temporary directory, cut off from the user's git configuration.
///
/// Set `FINGERCODE_TEST_GIT` to run the suite against a git other than `/usr/bin/git`.
struct TestRepository {
    let git: GitClient
    /// Holds this repository and anything else the test creates next to it; deleted by `remove()`.
    let sandbox: URL
    let root: URL

    static var executable: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["FINGERCODE_TEST_GIT"] ?? "/usr/bin/git")
    }

    static func environment(home: URL) -> [String: String] {
        [
            "PATH": "/usr/bin:/bin", "HOME": home.path, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            // Lets submodule tests clone from a local path, which git otherwise refuses since 2.38.1.
            "GIT_ALLOW_PROTOCOL": "file",
        ]
    }

    /// Creates an empty repository on branch `main` with a committer identity of its own.
    static func make(commandLog: GitCommandLog? = nil) async throws -> TestRepository {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(
            "GitKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        // Git reports canonical paths (`/private/var/…`), so the sandbox is canonical from the start.
        let canonical = try #require(try temporary.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let sandbox = URL(fileURLWithPath: canonical, isDirectory: true)
        let git = GitClient(executable: executable, environment: environment(home: sandbox), commandLog: commandLog)
        let repository = TestRepository(git: git, sandbox: sandbox, root: sandbox.appendingPathComponent("repo"))
        try FileManager.default.createDirectory(at: repository.root, withIntermediateDirectories: true)
        try await repository.run("init", "--quiet", "--initial-branch=main")
        try await repository.configureIdentity()
        return repository
    }

    func remove() {
        try? FileManager.default.removeItem(at: sandbox)
    }

    /// The same sandbox and client, pointed at another repository inside it.
    func sibling(_ name: String) -> TestRepository {
        TestRepository(git: git, sandbox: sandbox, root: sandbox.appendingPathComponent(name))
    }

    /// A client whose commits carry the given author and a fixed date.
    func client(author: String, email: String, date: String = "2024-01-02T03:04:05+00:00") -> GitClient {
        var environment = git.environment
        environment["GIT_AUTHOR_NAME"] = author
        environment["GIT_AUTHOR_EMAIL"] = email
        environment["GIT_AUTHOR_DATE"] = date
        environment["GIT_COMMITTER_DATE"] = date
        return GitClient(executable: git.executable, environment: environment)
    }

    func configureIdentity() async throws {
        try await run("config", "user.name", "Test Author")
        try await run("config", "user.email", "author@example.com")
    }

    /// Runs git in the repository and returns its trimmed output.
    @discardableResult
    func run(_ arguments: String...) async throws -> String {
        try await git.text(arguments, in: root)
    }

    func write(_ content: String, to path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
    }

    func read(_ path: String) throws -> String {
        String(decoding: try Data(contentsOf: root.appendingPathComponent(path)), as: UTF8.self)
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path)
    }

    /// Writes `files`, stages everything and commits; returns the new commit's hash.
    @discardableResult
    func commit(_ message: String, files: [String: String] = [:]) async throws -> String {
        for (path, content) in files { try write(content, to: path) }
        try await run("add", "--all")
        try await run("commit", "--quiet", "--allow-empty", "--message", message)
        return try await run("rev-parse", "HEAD")
    }

    /// The staged content of a file, byte for byte.
    func indexContent(of path: String) async throws -> String {
        String(decoding: try await git.checked(["show", ":\(path)"], in: root), as: UTF8.self)
    }

    /// Commit subjects of the current branch, oldest first.
    func subjects() async throws -> [String] {
        try await run("log", "--reverse", "--format=%s").split(separator: "\n").map(String.init)
    }

    /// Creates a bare repository in the sandbox to push to and fetch from, registered here as `origin`.
    func addBareRemote() async throws -> URL {
        let remote = sandbox.appendingPathComponent("remote.git")
        try await git.checked(["init", "--quiet", "--bare", "--initial-branch=main", remote.path], in: sandbox)
        try await git.addRemote(name: "origin", url: remote.path, at: root)
        return remote
    }

    /// Clones `remote` into the sandbox as a second working copy with an identity of its own.
    func clone(_ remote: URL, as name: String) async throws -> TestRepository {
        let other = sibling(name)
        try await git.clone(remote.path, into: other.root)
        try await other.configureIdentity()
        return other
    }
}

extension GitDiff.Hunk {
    /// Indices of the changed lines written like `"+added text"` or `"-removed text"`.
    func indices(of markers: String...) throws -> IndexSet {
        var result = IndexSet()
        for marker in markers {
            let kind: GitDiff.Line.Kind = marker.hasPrefix("+") ? .added : .removed
            let text = String(marker.dropFirst())
            result.insert(try #require(lines.firstIndex { $0.kind == kind && $0.text == text }))
        }
        return result
    }

    /// The hunk as patch text, for compact expectations.
    var rendered: [String] {
        lines.map { line in
            switch line.kind {
            case .context: " " + line.text
            case .added: "+" + line.text
            case .removed: "-" + line.text
            case .noNewline: "\\ " + line.text
            }
        }
    }
}
