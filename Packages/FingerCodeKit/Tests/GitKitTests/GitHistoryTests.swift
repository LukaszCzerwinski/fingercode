import Foundation
import Testing

@testable import GitKit

@Suite struct GitHistoryTests {
    @Test func parsesLogRecords() {
        let record = [
            "aaaa", "bbbb cccc", "Ann Author", "ann@example.com", "1700000000", "1700000100", "HEAD -> main, tag: v1",
            "Subject line", "Body line one\n\nBody, with a comma\n",
        ].joined(separator: "\0")
        let root = ["dddd", "", "Bob", "bob@example.com", "1", "2", "", "Root", "\n"].joined(separator: "\0")
        let commits = GitCommit.parse(Data("\u{1E}\(record)\n\u{1E}\(root)\n".utf8))
        #expect(commits.count == 2)
        #expect(commits[0].hash == "aaaa" && commits[0].parents == ["bbbb", "cccc"])
        #expect(commits[0].authorName == "Ann Author" && commits[0].authorEmail == "ann@example.com")
        #expect(commits[0].authorDate == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(commits[0].committerDate == Date(timeIntervalSince1970: 1_700_000_100))
        #expect(commits[0].refs == ["HEAD -> main", "tag: v1"])
        #expect(commits[0].subject == "Subject line" && commits[0].body == "Body line one\n\nBody, with a comma")
        #expect(commits[1].parents.isEmpty && commits[1].refs.isEmpty && commits[1].body.isEmpty)
    }

    /// Five commits by two authors, touching different files.
    private func makeHistory() async throws -> (repository: TestRepository, hashes: [String]) {
        let repository = try await TestRepository.make()
        let ann = repository.client(
            author: "Ann Other", email: "ann@elsewhere.example", date: "2023-05-06T07:08:09+00:00")
        var hashes = [try await repository.commit("Add readme", files: ["README.md": "readme\n"])]
        hashes.append(
            try await repository.commit("Add parser\n\nHandles the FIRST format.", files: ["src/parser.txt": "1\n"]))
        try repository.write("2\n", to: "src/parser.txt")
        try await ann.stageAll(at: repository.root)
        hashes.append(try await ann.commit(message: "Fix parser bug", at: repository.root))
        hashes.append(try await repository.commit("Update readme", files: ["README.md": "readme 2\n"]))
        hashes.append(try await repository.commit("Add tests", files: ["tests/t.txt": "t\n"]))
        return (repository, hashes)
    }

    @Test func listsCommitsWithAllFields() async throws {
        let (repository, hashes) = try await makeHistory()
        defer { repository.remove() }
        try await repository.run("tag", "v1", hashes[2])
        let commits = try await repository.git.log(at: repository.root)
        #expect(commits.map(\.hash) == hashes.reversed())
        #expect(commits.map(\.subject) == ["Add tests", "Update readme", "Fix parser bug", "Add parser", "Add readme"])
        #expect(commits.map(\.parents) == [[hashes[3]], [hashes[2]], [hashes[1]], [hashes[0]], []])
        #expect(commits[0].refs == ["HEAD -> main"] && commits[2].refs == ["tag: v1"] && commits[1].refs.isEmpty)
        #expect(commits[3].body == "Handles the FIRST format.")
        #expect(commits[0].authorName == "Test Author" && commits[0].authorEmail == "author@example.com")
        #expect(commits[2].authorName == "Ann Other" && commits[2].authorEmail == "ann@elsewhere.example")
        let fixed = try #require(ISO8601DateFormatter().date(from: "2023-05-06T07:08:09Z"))
        #expect(commits[2].authorDate == fixed && commits[2].committerDate == fixed)
    }

    @Test func pagesThroughHistory() async throws {
        let (repository, hashes) = try await makeHistory()
        defer { repository.remove() }
        let git = repository.git
        let newestFirst = Array(hashes.reversed())
        #expect(try await git.log(GitLogQuery(limit: 2), at: repository.root).map(\.hash) == Array(newestFirst[0..<2]))
        #expect(
            try await git.log(GitLogQuery(skip: 2, limit: 2), at: repository.root).map(\.hash)
                == Array(newestFirst[2..<4]))
        #expect(try await git.log(GitLogQuery(skip: 4, limit: 2), at: repository.root).map(\.hash) == [newestFirst[4]])
        #expect(try await git.log(GitLogQuery(skip: 5, limit: 2), at: repository.root).isEmpty)
        #expect(try await git.log(GitLogQuery(limit: nil), at: repository.root).count == 5)
    }

    @Test func filtersByAuthorMessagePathAndRevision() async throws {
        let (repository, hashes) = try await makeHistory()
        defer { repository.remove() }
        let git = repository.git
        func subjects(_ query: GitLogQuery) async throws -> [String] {
            try await git.log(query, at: repository.root).map(\.subject)
        }
        #expect(try await subjects(GitLogQuery(author: "ann other")) == ["Fix parser bug"])
        #expect(try await subjects(GitLogQuery(author: "elsewhere.example")) == ["Fix parser bug"])
        #expect(try await subjects(GitLogQuery(grep: "PARSER")) == ["Fix parser bug", "Add parser"])
        #expect(try await subjects(GitLogQuery(grep: "first format")) == ["Add parser"])
        // Search text is literal: a regular expression matches nothing.
        #expect(try await subjects(GitLogQuery(grep: "pars.r")).isEmpty)
        #expect(
            try await subjects(GitLogQuery(author: "Test Author", grep: "readme")) == ["Update readme", "Add readme"])
        #expect(try await subjects(GitLogQuery(paths: ["src"])) == ["Fix parser bug", "Add parser"])
        #expect(
            try await subjects(GitLogQuery(paths: ["README.md", "tests/t.txt"])) == [
                "Add tests", "Update readme", "Add readme",
            ])
        #expect(try await subjects(GitLogQuery(skip: 1, limit: 1, paths: ["README.md"])) == ["Add readme"])
        #expect(try await subjects(GitLogQuery(revision: hashes[1])) == ["Add parser", "Add readme"])

        try await repository.run("switch", "--quiet", "--create", "side", hashes[0])
        try await repository.commit("Side work")
        #expect(try await subjects(GitLogQuery()) == ["Side work", "Add readme"])
        #expect(try await subjects(GitLogQuery(allRefs: true)).count == 6)
        await #expect(throws: GitError.self) { try await subjects(GitLogQuery(revision: "no-such-revision")) }
    }

    @Test func emptyRepositoryHasEmptyHistory() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        #expect(try await repository.git.log(at: repository.root).isEmpty)
        await #expect(throws: GitError.self) { try await repository.git.log(at: repository.sandbox) }
    }

    @Test func followsFileHistoryAcrossRename() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let body = (1...10).map { "line \($0)\n" }.joined()
        try await repository.commit("create", files: ["old.txt": body])
        try await repository.commit("unrelated", files: ["other.txt": "o\n"])
        try await repository.run("mv", "old.txt", "new.txt")
        try await repository.commit("rename")
        try await repository.commit("edit", files: ["new.txt": body + "more\n"])

        let history = try await repository.git.fileHistory(of: "new.txt", at: repository.root)
        #expect(history.map(\.subject) == ["edit", "rename", "create"])
        #expect(
            try await repository.git.fileHistory(of: "new.txt", skip: 1, limit: 1, at: repository.root).map(\.subject)
                == ["rename"])
        // Without following, history ends where the name first appears.
        let plain = try await repository.git.log(GitLogQuery(paths: ["new.txt"]), at: repository.root)
        #expect(plain.map(\.subject) == ["edit", "rename"])
    }

    @Test func showsCommitDetailsIncludingRootAndMerge() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let root = try await repository.commit("root", files: ["a.txt": "a\n"])
        let second = try await repository.commit("second\n\nbody", files: ["a.txt": "A\n", "b.txt": "b\n"])
        let git = repository.git

        let details = try await git.commitDetails(second, at: repository.root)
        #expect(details.commit.hash == second && details.commit.subject == "second" && details.commit.body == "body")
        #expect(details.diff.files.map(\.path) == ["a.txt", "b.txt"])
        #expect(details.diff.files.map(\.status) == [.modified, .added])
        #expect(details.diff.files[0].hunks[0].rendered == ["-a", "+A"])

        let first = try await git.commitDetails(root, at: repository.root)
        #expect(first.commit.parents.isEmpty)
        #expect(first.diff.files.map(\.status) == [.added])
        #expect(first.diff.files[0].hunks[0].rendered == ["+a"])

        try await repository.run("switch", "--quiet", "--create", "side", root)
        try await repository.commit("side", files: ["side.txt": "s\n"])
        try await repository.run("switch", "--quiet", "main")
        #expect(try await git.merge("side", at: repository.root) == .completed)
        let merge = try await git.commitDetails("HEAD", at: repository.root)
        #expect(merge.commit.parents.count == 2)
        // Against the first parent a merge shows what it brought in.
        #expect(merge.diff.files.map(\.path) == ["side.txt"])
        await #expect(throws: GitError.self) { try await git.commitDetails("missing", at: repository.root) }
    }

    @Test func blamesLinesToCommits() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let ann = repository.client(
            author: "Ann Other", email: "ann@elsewhere.example", date: "2023-05-06T07:08:09+00:00")
        let first = try await repository.commit("write file", files: ["my file.txt": "one\ntwo\nthree\nfour\n"])
        try repository.write("one\nTWO\nthree\nfour\n", to: "my file.txt")
        try await ann.stageAll(at: repository.root)
        let second = try await ann.commit(message: "change two", at: repository.root)

        var ranges = try await repository.git.blame(path: "my file.txt", at: repository.root)
        #expect(ranges.map(\.commit) == [first, second, first])
        #expect(ranges.map(\.lines) == [1..<2, 2..<3, 3..<5])
        #expect(ranges.map(\.originalStartLine) == [1, 2, 3])
        #expect(ranges.map(\.summary) == ["write file", "change two", "write file"])
        #expect(ranges.map(\.authorName) == ["Test Author", "Ann Other", "Test Author"])
        #expect(ranges[1].authorEmail == "ann@elsewhere.example")
        #expect(ranges[1].authorDate == ISO8601DateFormatter().date(from: "2023-05-06T07:08:09Z"))
        #expect(ranges.allSatisfy { $0.originalPath == "my file.txt" && !$0.isUncommitted })

        // The work tree is blamed by default, so an unsaved edit shows up as uncommitted.
        try repository.write("one\nTWO\nthree\nfour\nfive\n", to: "my file.txt")
        ranges = try await repository.git.blame(path: "my file.txt", at: repository.root)
        #expect(ranges.last?.isUncommitted == true && ranges.last?.lines == 5..<6)

        ranges = try await repository.git.blame(path: "my file.txt", revision: first, at: repository.root)
        #expect(ranges.map(\.commit) == [first] && ranges.map(\.lines) == [1..<5])
        await #expect(throws: GitError.self) {
            try await repository.git.blame(path: "missing.txt", at: repository.root)
        }
    }

    @Test func cherryPicksAndReverts() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("base", files: ["a.txt": "a\n"])
        try await repository.run("switch", "--quiet", "--create", "side")
        let one = try await repository.commit("side one", files: ["one.txt": "1\n"])
        let two = try await repository.commit("side two", files: ["two.txt": "2\n"])
        try await repository.run("switch", "--quiet", "main")
        let git = repository.git

        #expect(try await git.cherryPick([one, two], at: repository.root) == .completed)
        #expect(try await repository.subjects() == ["base", "side one", "side two"])
        #expect(repository.exists("one.txt") && repository.exists("two.txt"))

        #expect(try await git.revert(["HEAD"], at: repository.root) == .completed)
        #expect(try await repository.subjects().last == "Revert \"side two\"")
        #expect(repository.exists("one.txt") && !repository.exists("two.txt"))
        await #expect(throws: GitError.self) { try await git.cherryPick(["missing"], at: repository.root) }
    }

    @Test func resetsInThreeModes() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let first = try await repository.commit("first", files: ["a.txt": "1\n"])
        let second = try await repository.commit("second", files: ["a.txt": "2\n"])
        let git = repository.git
        func state() async throws -> (head: String, index: String, workTree: String) {
            (
                try await repository.run("rev-parse", "HEAD"), try await repository.indexContent(of: "a.txt"),
                try repository.read("a.txt")
            )
        }

        try await git.reset(to: first, mode: .soft, at: repository.root)
        #expect(try await state() == (first, "2\n", "2\n"))
        try await git.reset(to: second, mode: .soft, at: repository.root)

        try await git.reset(to: first, mode: .mixed, at: repository.root)
        #expect(try await state() == (first, "1\n", "2\n"))

        try await git.reset(to: second, mode: .hard, at: repository.root)
        #expect(try await state() == (second, "2\n", "2\n"))
        try repository.write("dirty\n", to: "a.txt")
        try await git.reset(to: "HEAD~1", mode: .hard, at: repository.root)
        #expect(try await state() == (first, "1\n", "1\n"))
    }

    @Test func checksOutCommitDetached() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let first = try await repository.commit("first", files: ["a.txt": "1\n"])
        try await repository.commit("second", files: ["a.txt": "2\n"])
        try await repository.git.checkoutDetached(first, at: repository.root)
        #expect(await repository.git.head(at: repository.root)?.isDetached == true)
        #expect(try repository.read("a.txt") == "1\n")
        #expect(try await repository.git.worktrees(at: repository.root).first?.isDetached == true)
        try await repository.git.switchBranch("main", at: repository.root)
        #expect(try repository.read("a.txt") == "2\n")
    }
}
