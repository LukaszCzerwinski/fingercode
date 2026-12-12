import Foundation
import Testing

@testable import GitKit

@Suite struct GitWorktreeTests {
    @Test func parsesPorcelainListInBothTerminations() {
        let records = [
            "worktree /repo", "HEAD 1111111111111111111111111111111111111111", "branch refs/heads/main", "",
            "worktree /work trees/fix", "HEAD 2222222222222222222222222222222222222222", "detached",
            "locked on a removable drive", "",
            "worktree /gone", "HEAD 3333333333333333333333333333333333333333", "branch refs/heads/feature/x",
            "prunable gitdir file points to non-existent location", "",
        ]
        for terminator in [UInt8(0), UInt8(ascii: "\n")] {
            let text = records.map { $0 + String(UnicodeScalar(terminator)) }.joined()
            let worktrees = GitWorktree.parse(Data(text.utf8), terminator: terminator)
            #expect(worktrees.map(\.path.path) == ["/repo", "/work trees/fix", "/gone"])
            #expect(worktrees.map(\.branch) == ["main", nil, "feature/x"])
            #expect(worktrees.map(\.isMain) == [true, false, false])
            #expect(worktrees.map(\.isDetached) == [false, true, false])
            #expect(worktrees.map(\.isLocked) == [false, true, false])
            #expect(worktrees.map(\.isPrunable) == [false, false, true])
            #expect(worktrees[1].head == "2222222222222222222222222222222222222222")
        }
    }

    @Test func parsesBareMainWorktree() {
        let worktrees = GitWorktree.parse(Data("worktree /srv/repo.git\0bare\0\0".utf8))
        #expect(worktrees.count == 1)
        #expect(worktrees[0].isBare && worktrees[0].isMain && worktrees[0].head.isEmpty)
    }

    @Test func addsListsAndRemovesWorktrees() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let first = try await repository.commit("first", files: ["a.txt": "a\n"])
        let second = try await repository.commit("second", files: ["b.txt": "b\n"])
        let git = repository.git

        let created = repository.sandbox.appendingPathComponent("work trees/new branch")
        let existing = repository.sandbox.appendingPathComponent("existing")
        let detached = repository.sandbox.appendingPathComponent("detached")
        try await repository.run("branch", "existing", first)
        try await git.addWorktree(
            path: created, branch: "feature/new", base: first, createBranch: true, at: repository.root)
        try await git.addWorktree(path: existing, branch: "existing", at: repository.root)
        try await git.addWorktree(path: detached, branch: nil, base: second, at: repository.root)

        // The main work tree always comes first; the order of the linked ones varies between git versions.
        let worktrees = try await git.worktrees(at: repository.root)
        #expect(worktrees.first?.path.path == repository.root.path)
        #expect(worktrees.map(\.isMain) == [true, false, false, false])
        let sorted = [repository.root, created, existing, detached].map { url in
            worktrees.first { $0.path.path == url.path }
        }
        #expect(sorted.map { $0?.branch } == ["main", "feature/new", "existing", nil])
        #expect(sorted.map { $0?.head } == [second, first, first, second])
        #expect(sorted.map { $0?.isDetached } == [false, false, false, true])
        #expect(FileManager.default.fileExists(atPath: created.appendingPathComponent("a.txt").path))
        #expect(!FileManager.default.fileExists(atPath: created.appendingPathComponent("b.txt").path))

        // Listing from inside a linked work tree gives the same answer.
        #expect(try await git.worktrees(at: created) == worktrees)

        try await git.removeWorktree(path: detached, at: repository.root)
        #expect(try await git.worktrees(at: repository.root).count == 3)
        #expect(!FileManager.default.fileExists(atPath: detached.path))
    }

    @Test func refusesToCheckOutABranchTwice() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first")
        let path = repository.sandbox.appendingPathComponent("second")
        await #expect(throws: GitError.self) {
            try await repository.git.addWorktree(path: path, branch: "main", at: repository.root)
        }
    }

    @Test func removalOfDirtyWorktreeNeedsForce() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["a.txt": "a\n"])
        let path = repository.sandbox.appendingPathComponent("dirty")
        try await repository.git.addWorktree(path: path, branch: "dirty", createBranch: true, at: repository.root)
        try Data("changed\n".utf8).write(to: path.appendingPathComponent("a.txt"))

        let error = await #expect(throws: GitError.self) {
            try await repository.git.removeWorktree(path: path, at: repository.root)
        }
        #expect(error?.message.contains("contains modified or untracked files") == true)
        #expect(FileManager.default.fileExists(atPath: path.path))

        try await repository.git.removeWorktree(path: path, force: true, at: repository.root)
        #expect(!FileManager.default.fileExists(atPath: path.path))
        #expect(try await repository.git.worktrees(at: repository.root).count == 1)
    }

    @Test func prunesWorktreesWhoseDirectoryIsGone() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first")
        let path = repository.sandbox.appendingPathComponent("vanishing")
        try await repository.git.addWorktree(path: path, branch: "vanishing", createBranch: true, at: repository.root)
        try FileManager.default.removeItem(at: path)

        let listed = try await repository.git.worktrees(at: repository.root)
        #expect(listed.map(\.isPrunable) == [false, true])
        try await repository.git.pruneWorktrees(at: repository.root)
        #expect(try await repository.git.worktrees(at: repository.root).map(\.branch) == ["main"])
    }

    @Test func countsCommitsAheadAndBehind() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("base")
        try await repository.run("switch", "--quiet", "--create", "feature")
        try await repository.commit("feature 1")
        try await repository.commit("feature 2")
        try await repository.run("switch", "--quiet", "main")
        try await repository.commit("main 1")

        let git = repository.git
        #expect(
            try await git.aheadBehind(of: "feature", relativeTo: "main", at: repository.root)
                == GitAheadBehind(ahead: 2, behind: 1))
        #expect(
            try await git.aheadBehind(of: "main", relativeTo: "feature", at: repository.root)
                == GitAheadBehind(ahead: 1, behind: 2))
        #expect(
            try await git.aheadBehind(of: "main", relativeTo: "main", at: repository.root)
                == GitAheadBehind(ahead: 0, behind: 0))
        await #expect(throws: GitError.self) {
            try await git.aheadBehind(of: "main", relativeTo: "no-such-branch", at: repository.root)
        }
    }

    @Test func resolvesRootAndGitDirectoryPerWorktree() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["sub/a.txt": "a\n"])
        let linked = repository.sandbox.appendingPathComponent("linked")
        try await repository.git.addWorktree(path: linked, branch: "linked", createBranch: true, at: repository.root)

        let subdirectory = repository.root.appendingPathComponent("sub")
        #expect(try await repository.git.repositoryRoot(at: subdirectory).path == repository.root.path)
        #expect(try await repository.git.gitDirectory(at: subdirectory).path == repository.root.path + "/.git")
        #expect(
            try await repository.git.gitDirectory(at: linked).path == repository.root.path + "/.git/worktrees/linked")
    }
}

@Suite struct GitBranchNameTests {
    @Test(arguments: [
        ("Fix login crash on iOS 18", "fix-login-crash-on-ios-18"),
        ("  Add: user's avatar (v2)!  ", "add-users-avatar-v2"),
        ("Zażółć gęślą jaźń", "zazolc-gesla-jazn"),
        ("feature/Übergrößen — straße", "feature-ubergrossen-strasse"),
        ("Привет, мир", "privet-mir"),
        ("...leading..dots.lock", "leading-dots-lock"),
        ("HEAD", "head"),
        ("@{upstream}", "upstream"),
    ])
    func slugifiesTitles(title: String, expected: String) {
        #expect(GitClient.suggestedBranchName(fromTitle: title) == expected)
    }

    @Test func titleWithoutLettersOrDigitsHasNoSuggestion() {
        #expect(GitClient.suggestedBranchName(fromTitle: "") == nil)
        #expect(GitClient.suggestedBranchName(fromTitle: " ?!… — ") == nil)
    }

    @Test func longTitlesAreCutAtAWordBoundary() {
        let title = "Refactor the transcript parser so that it streams events instead of loading the whole file"
        #expect(GitClient.suggestedBranchName(fromTitle: title) == "refactor-the-transcript-parser-so-that-it-streams")
        #expect(GitClient.suggestedBranchName(fromTitle: title, maxLength: 8) == "refactor")
        #expect(GitClient.suggestedBranchName(fromTitle: title, maxLength: 12) == "refactor-the")
        // A single enormous word has no boundary to cut at.
        #expect(
            GitClient.suggestedBranchName(fromTitle: String(repeating: "a", count: 80))
                == String(repeating: "a", count: 50))
    }

    static let candidateNames = [
        "main", "feature/login", "a", "v1.0", "über", "with-dash", "x@y", "a.b", "{braces}", "ends.lockx",
        "", "HEAD", "-leading-dash", "/leading", "trailing/", "double//slash", "dot..dot", "ends.", "ends.lock",
        "inner.lock/x", ".hidden", "dir/.hidden", "has space", "tilde~1", "caret^", "colon:x", "question?", "star*",
        "bracket[", "back\\slash", "at@{brace", "tab\there", "del\u{7F}",
    ]

    @Test func validationAgreesWithGit() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        for name in Self.candidateNames {
            let result = try await repository.git.run(["check-ref-format", "--branch", name], in: repository.root)
            #expect(
                GitClient.isValidBranchName(name) == result.succeeded, "disagreement about \(name.debugDescription)")
        }
    }

    @Test func loneAtSignIsRejected() {
        // `check-ref-format --branch @` succeeds only because it expands `@` to the current branch first.
        #expect(!GitClient.isValidBranchName("@"))
    }

    @Test func everySuggestionIsValid() {
        for title in ["Fix login", "@{", "a..b", "x.lock", "-start", "~^:?*[\\", "über/straße"] {
            if let name = GitClient.suggestedBranchName(fromTitle: title) {
                #expect(GitClient.isValidBranchName(name), "\(name) from \(title)")
            }
        }
    }
}

@Suite struct GitVersionTests {
    @Test func parsesVersionStrings() {
        #expect(GitVersion.parse("git version 2.39.5 (Apple Git-154)") == GitVersion(major: 2, minor: 39, patch: 5))
        #expect(GitVersion.parse("git version 2.33.0") == GitVersion(major: 2, minor: 33))
        #expect(GitVersion.parse("git version 2.46.0.rc1.windows.1") == GitVersion(major: 2, minor: 46))
        #expect(GitVersion.parse("git version 3.0") == GitVersion(major: 3, minor: 0))
        #expect(GitVersion.parse("not git") == nil)
        #expect(GitVersion(major: 2, minor: 36) > GitVersion(major: 2, minor: 9, patch: 5))
    }

    @Test func asksTheExecutable() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        #expect(try await repository.git.version() >= GitVersion(major: 2, minor: 28))
    }
}
