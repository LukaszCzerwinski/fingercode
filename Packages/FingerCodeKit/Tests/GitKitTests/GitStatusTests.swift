import Foundation
import Testing

@testable import GitKit

@Suite struct GitStatusTests {
    private func data(_ records: [String]) -> Data { Data(records.joined(separator: "\0").utf8) + Data([0]) }

    @Test func parsesBranchHeaders() {
        let status = GitStatus.parse(
            data([
                "# branch.oid 1234abcd", "# branch.head main", "# branch.upstream origin/main", "# branch.ab +2 -5",
            ]))
        #expect(status.branch == "main")
        #expect(status.commit == "1234abcd")
        #expect(status.upstream == "origin/main")
        #expect(status.ahead == 2)
        #expect(status.behind == 5)
    }

    @Test func parsesEveryRecordTypeIncludingPathsWithSpaces() {
        let status = GitStatus.parse(
            data([
                "1 .M N... 100644 100644 100644 aaa bbb src/my file.swift",
                "1 A. N... 000000 100644 100644 aaa bbb added.txt",
                "2 R. N... 100644 100644 100644 aaa bbb R100 new name.txt", "old name.txt",
                "u UU N... 100644 100644 100644 100644 aaa bbb ccc conflict.txt",
                "? untracked dir/",
                "! build/",
                "x something from the future",
            ]))
        #expect(
            status.entries.map(\.path) == [
                "src/my file.swift", "added.txt", "new name.txt", "conflict.txt", "untracked dir/", "build/",
            ])
        #expect(status.entries.map(\.kind) == [.changed, .changed, .renamed, .unmerged, .untracked, .ignored])
        #expect(status.entries[0].isUnstaged && !status.entries[0].isStaged)
        #expect(status.entries[1].isStaged && !status.entries[1].isUnstaged)
        #expect(status.entries[2].originalPath == "old name.txt")
    }

    @Test func detachedAndInitialHeadsHaveNoBranchOrCommit() {
        let status = GitStatus.parse(data(["# branch.oid (initial)", "# branch.head (detached)"]))
        #expect(status.branch == nil)
        #expect(status.commit == nil)
    }
}

@Suite struct GitClientTests {
    private func makeRepository() async throws -> (GitClient, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let git = GitClient(
            executable: URL(fileURLWithPath: "/usr/bin/git"),
            environment: [
                "PATH": "/usr/bin:/bin", "HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1",
                "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.com",
                "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.com",
            ])
        _ = try await git.output(["init", "-q", "-b", "main"], in: root)
        return (git, root)
    }

    @Test func statusAndFileListReflectARealRepository() async throws {
        let (git, root) = try await makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("ignored/\n".utf8).write(to: root.appendingPathComponent(".gitignore"))
        try Data("one\n".utf8).write(to: root.appendingPathComponent("tracked.txt"))
        _ = try await git.output(["add", "."], in: root)
        _ = try await git.output(["commit", "-q", "-m", "init"], in: root)
        try Data("two\n".utf8).write(to: root.appendingPathComponent("tracked.txt"))
        try Data().write(to: root.appendingPathComponent("new file.txt"))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("ignored"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("ignored/x.o"))

        let status = try #require(await git.status(at: root))
        #expect(status.branch == "main")
        #expect(status.entries.first { $0.path == "tracked.txt" }?.worktree == "M")
        #expect(status.entries.first { $0.path == "new file.txt" }?.kind == .untracked)
        #expect(status.entries.first { $0.path == "ignored/" }?.kind == .ignored)

        let files = try #require(await git.listFiles(at: root))
        #expect(Set(files) == [".gitignore", "tracked.txt", "new file.txt"])
        #expect(await git.head(at: root) == GitHead(name: "main", isDetached: false))
    }

    @Test func nonRepositoryYieldsNil() async {
        let git = GitClient(executable: URL(fileURLWithPath: "/usr/bin/git"), environment: ["PATH": "/usr/bin"])
        #expect(await git.status(at: URL(fileURLWithPath: "/private/var/empty")) == nil)
    }

    @Test func derivesFolderNameFromRemote() {
        #expect(GitClient.defaultFolderName(forRemote: "git@github.com:owner/repo.git") == "repo")
        #expect(GitClient.defaultFolderName(forRemote: "https://example.com/a/b/") == "b")
        #expect(GitClient.defaultFolderName(forRemote: "  ") == nil)
    }
}
