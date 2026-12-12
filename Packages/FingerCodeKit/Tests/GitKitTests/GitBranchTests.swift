import Foundation
import Testing

@testable import GitKit

@Suite struct GitBranchTests {
    @Test func createsSwitchesRenamesAndDeletesBranches() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let first = try await repository.commit("first")
        let second = try await repository.commit("second subject")
        let git = repository.git

        try await git.createBranch("feature/one", from: first, at: repository.root)
        try await git.createBranch("żółw", at: repository.root)
        var branches = try await git.branches(at: repository.root)
        #expect(branches.map(\.name) == ["feature/one", "main", "żółw"])
        #expect(branches.map(\.commit) == [first, second, second])
        #expect(branches.map(\.isHead) == [false, true, false])
        #expect(branches.map(\.subject) == ["first", "second subject", "second subject"])
        #expect(branches.allSatisfy { !$0.isRemote && $0.upstream == nil && $0.ref == "refs/heads/\($0.name)" })
        #expect(branches[1].worktreePath == repository.root.path && branches[0].worktreePath == nil)
        #expect(abs(branches[1].committerDate.timeIntervalSinceNow) < 300)

        try await git.switchBranch("feature/one", at: repository.root)
        #expect(await git.head(at: repository.root) == GitHead(name: "feature/one", isDetached: false))
        try await git.switchBranch("fresh", create: true, from: "main", at: repository.root)
        #expect(try await repository.run("rev-parse", "HEAD") == second)

        try await git.renameBranch("feature/one", to: "feature/renamed", at: repository.root)
        branches = try await git.branches(at: repository.root)
        #expect(branches.map(\.name) == ["feature/renamed", "fresh", "main", "żółw"])
        #expect(branches.first { $0.isHead }?.name == "fresh")

        try await git.deleteBranch("żółw", at: repository.root)
        await #expect(throws: GitError.self) { try await git.deleteBranch("fresh", at: repository.root) }
        await #expect(throws: GitError.self) { try await git.createBranch("bad..name", at: repository.root) }
        await #expect(throws: GitError.self) { try await git.switchBranch("missing", at: repository.root) }
        #expect(try await git.branches(at: repository.root).map(\.name) == ["feature/renamed", "fresh", "main"])
    }

    @Test func deletingUnmergedBranchNeedsForce() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first")
        try await repository.run("switch", "--quiet", "--create", "unmerged")
        try await repository.commit("only here")
        try await repository.run("switch", "--quiet", "main")

        let error = await #expect(throws: GitError.self) {
            try await repository.git.deleteBranch("unmerged", at: repository.root)
        }
        #expect(error?.message.contains("not fully merged") == true)
        try await repository.git.deleteBranch("unmerged", force: true, at: repository.root)
        #expect(try await repository.git.branches(at: repository.root).map(\.name) == ["main"])
    }

    @Test func tracksUpstreamAheadBehindAndGone() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first")
        let remote = try await repository.addBareRemote()
        let git = repository.git
        try await git.push(remote: "origin", branch: "main", setUpstream: true, at: repository.root)
        try await git.createBranch("topic", at: repository.root)
        try await git.push(remote: "origin", branch: "topic", at: repository.root)

        var branches = try await git.branches(at: repository.root)
        #expect(branches.map(\.name) == ["main", "topic", "origin/main", "origin/topic"])
        #expect(branches.map(\.isRemote) == [false, false, true, true])
        #expect(branches[0].upstream == "origin/main" && branches[1].upstream == nil)
        #expect(try await git.branches(includeRemotes: false, at: repository.root).map(\.name) == ["main", "topic"])

        try await git.setUpstream("origin/topic", for: "topic", at: repository.root)
        #expect(try await git.branches(at: repository.root)[1].upstream == "origin/topic")
        try await git.setUpstream(nil, for: "topic", at: repository.root)
        #expect(try await git.branches(at: repository.root)[1].upstream == nil)
        try await git.setUpstream("origin/topic", for: "topic", at: repository.root)

        // Someone else pushes two commits while one is made here.
        let other = try await repository.clone(remote, as: "other")
        try await other.commit("theirs 1")
        try await other.commit("theirs 2")
        try await other.git.push(at: other.root)
        try await repository.commit("mine")
        try await git.fetch(at: repository.root)
        branches = try await git.branches(at: repository.root)
        #expect(branches[0].ahead == 1 && branches[0].behind == 2 && !branches[0].isUpstreamGone)
        #expect(branches[1].ahead == 0 && branches[1].behind == 0)

        // The topic branch disappears on the remote; pruning notices.
        try await other.run("push", "--quiet", "origin", "--delete", "topic")
        try await git.fetch(prune: true, at: repository.root)
        branches = try await git.branches(at: repository.root)
        #expect(branches.map(\.name) == ["main", "topic", "origin/main"])
        #expect(branches[1].isUpstreamGone && branches[1].upstream == "origin/topic")
    }

    @Test func remoteHeadPointerIsNotABranch() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first")
        let remote = try await repository.addBareRemote()
        try await repository.git.push(remote: "origin", branch: "main", at: repository.root)
        let other = try await repository.clone(remote, as: "other")
        // A clone has `refs/remotes/origin/HEAD`, a symbolic ref.
        #expect(try await other.run("symbolic-ref", "refs/remotes/origin/HEAD") == "refs/remotes/origin/main")
        #expect(try await other.git.branches(at: other.root).map(\.name) == ["main", "origin/main"])
    }

    @Test func parsesTrackingDescriptions() {
        #expect(GitBranch.parseTrack("") == (0, 0, false))
        #expect(GitBranch.parseTrack("[ahead 3]") == (3, 0, false))
        #expect(GitBranch.parseTrack("[behind 12]") == (0, 12, false))
        #expect(GitBranch.parseTrack("[ahead 1, behind 2]") == (1, 2, false))
        #expect(GitBranch.parseTrack("[gone]") == (0, 0, true))
    }

    @Test func listsCreatesAndDeletesTags() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let first = try await repository.commit("first commit")
        let second = try await repository.commit("second commit")
        let git = repository.git
        #expect(try await git.tags(at: repository.root).isEmpty)

        try await git.createTag("v1.0", revision: first, at: repository.root)
        try await git.createTag("v2.0", message: "Release two\n\nWith notes.", at: repository.root)
        let tags = try await git.tags(at: repository.root)
        #expect(tags.map(\.name) == ["v1.0", "v2.0"])
        #expect(tags.map(\.commit) == [first, second])
        #expect(tags.map(\.isAnnotated) == [false, true])
        #expect(tags.map(\.subject) == ["first commit", "Release two"])
        #expect(try await repository.run("tag", "--list", "--format=%(contents:body)", "v2.0") == "With notes.")

        await #expect(throws: GitError.self) { try await git.createTag("v1.0", at: repository.root) }
        try await git.deleteTag("v1.0", at: repository.root)
        #expect(try await git.tags(at: repository.root).map(\.name) == ["v2.0"])
    }

    @Test func listsAddsAndRemovesRemotes() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let git = repository.git
        #expect(try await git.remotes(at: repository.root).isEmpty)

        try await git.addRemote(name: "origin", url: "https://example.com/team/project.git", at: repository.root)
        try await git.addRemote(name: "backup", url: "/srv/git/with space.git", at: repository.root)
        try await repository.run("remote", "set-url", "--push", "origin", "git@example.com:team/project.git")
        let remotes = try await git.remotes(at: repository.root)
        #expect(remotes.map(\.name) == ["backup", "origin"])
        #expect(remotes.map(\.fetchURL) == ["/srv/git/with space.git", "https://example.com/team/project.git"])
        #expect(remotes.map(\.pushURL) == [nil, "git@example.com:team/project.git"])

        await #expect(throws: GitError.self) {
            try await git.addRemote(name: "origin", url: "elsewhere", at: repository.root)
        }
        try await git.removeRemote(name: "backup", at: repository.root)
        #expect(try await git.remotes(at: repository.root).map(\.name) == ["origin"])
    }

    @Test func parsesRemoteListWithPartialCloneFilter() {
        let text = "origin\thttps://example.com/a.git (fetch) [blob:none]\norigin\thttps://example.com/a.git (push)\n"
        #expect(
            GitRemote.parse(text) == [GitRemote(name: "origin", fetchURL: "https://example.com/a.git", pushURL: nil)])
    }
}

@Suite struct GitSyncTests {
    /// Two working copies of one bare remote, with `main` pushed and tracked in both.
    private func makePair() async throws -> (mine: TestRepository, theirs: TestRepository) {
        let mine = try await TestRepository.make()
        try await mine.commit("first", files: ["shared.txt": "base\n"])
        let remote = try await mine.addBareRemote()
        try await mine.git.push(remote: "origin", branch: "main", setUpstream: true, at: mine.root)
        return (mine, try await mine.clone(remote, as: "theirs"))
    }

    @Test func pushesFetchesAndFastForwards() async throws {
        let (mine, theirs) = try await makePair()
        defer { mine.remove() }
        let pushed = try await theirs.commit("theirs", files: ["theirs.txt": "t\n"])
        try await theirs.git.push(at: theirs.root)

        #expect(try await mine.run("rev-parse", "origin/main") != pushed)
        let summary = try await mine.git.fetch(remote: "origin", at: mine.root)
        #expect(summary.contains("main"))
        #expect(try await mine.run("rev-parse", "origin/main") == pushed)
        #expect(!mine.exists("theirs.txt"))

        #expect(try await mine.git.pull(.fastForwardOnly, at: mine.root) == .completed)
        #expect(try await mine.run("rev-parse", "HEAD") == pushed)
        #expect(mine.exists("theirs.txt"))
    }

    @Test func fetchesAllRemotes() async throws {
        let (mine, theirs) = try await makePair()
        defer { mine.remove() }
        try await mine.git.addRemote(name: "peer", url: theirs.root.path, at: mine.root)
        let commit = try await theirs.commit("peer work")
        try await mine.git.fetch(all: true, at: mine.root)
        #expect(try await mine.run("rev-parse", "peer/main") == commit)
        await #expect(throws: GitError.self) { try await mine.git.fetch(remote: "nowhere", at: mine.root) }
    }

    @Test func pullsDivergedBranchesByStrategy() async throws {
        let (mine, theirs) = try await makePair()
        defer { mine.remove() }
        try await theirs.commit("theirs", files: ["theirs.txt": "t\n"])
        try await theirs.git.push(at: theirs.root)
        try await mine.commit("mine", files: ["mine.txt": "m\n"])

        // Diverged: fast-forward is impossible, and since git 2.34 an unconfigured pull refuses to choose for
        // the user (older versions merge with a warning).
        await #expect(throws: GitError.self) { try await mine.git.pull(.fastForwardOnly, at: mine.root) }
        if try await mine.git.version() >= GitVersion(major: 2, minor: 34) {
            await #expect(throws: GitError.self) { try await mine.git.pull(at: mine.root) }
        }
        #expect(try await mine.subjects() == ["first", "mine"])

        #expect(try await mine.git.pull(.rebase, at: mine.root) == .completed)
        #expect(try await mine.subjects() == ["first", "theirs", "mine"])

        try await theirs.commit("theirs again", files: ["theirs.txt": "t2\n"])
        try await theirs.git.push(at: theirs.root)
        try await mine.commit("mine again", files: ["mine.txt": "m2\n"])
        #expect(try await mine.git.pull(.merge, remote: "origin", branch: "main", at: mine.root) == .completed)
        let head = try #require(try await mine.git.log(GitLogQuery(limit: 1), at: mine.root).first)
        #expect(head.parents.count == 2)

        // With the choice configured, the default strategy follows it.
        try await theirs.commit("theirs third", files: ["theirs.txt": "t3\n"])
        try await theirs.git.push(at: theirs.root)
        try await mine.commit("mine third", files: ["mine.txt": "m3\n"])
        try await mine.run("config", "pull.rebase", "true")
        #expect(try await mine.git.pull(at: mine.root) == .completed)
        let subjects = try await mine.subjects()
        #expect(subjects.last == "mine third" && subjects.contains("theirs third"))
        #expect(try await mine.git.log(GitLogQuery(limit: 1), at: mine.root).first?.parents.count == 1)
    }

    @Test func pullThatConflictsStopsInTheMiddle() async throws {
        let (mine, theirs) = try await makePair()
        defer { mine.remove() }
        try await theirs.commit("theirs", files: ["shared.txt": "theirs\n"])
        try await theirs.git.push(at: theirs.root)
        try await mine.commit("mine", files: ["shared.txt": "mine\n"])

        let outcome = try await mine.git.pull(.rebase, at: mine.root)
        guard case .stopped(.rebasing, let message) = outcome else {
            Issue.record("expected the rebase to stop, got \(outcome)")
            return
        }
        #expect(message.contains("shared.txt"))
        #expect(try await mine.git.conflictedPaths(at: mine.root) == ["shared.txt"])
        try await mine.git.abortOperation(at: mine.root)
        #expect(try mine.read("shared.txt") == "mine\n")
    }

    @Test func pushRejectsNonFastForwardAndForcesOnlyWithLease() async throws {
        let (mine, theirs) = try await makePair()
        defer { mine.remove() }
        try await mine.commit("second", files: ["a.txt": "a\n"])
        try await mine.git.push(at: mine.root)

        // Rewriting a pushed commit makes a plain push fail.
        try await mine.git.commit(message: "second, reworded", amend: true, at: mine.root)
        let rejection = await #expect(throws: GitError.self) { try await mine.git.push(at: mine.root) }
        #expect(rejection?.message.contains("rejected") == true)
        try await mine.git.push(forceWithLease: true, at: mine.root)
        #expect(try await mine.run("rev-parse", "origin/main") == (try await mine.run("rev-parse", "HEAD")))

        // The lease protects work that arrived on the remote since the last fetch.
        try await theirs.run("pull", "--quiet", "--rebase")
        let unseen = try await theirs.commit("unseen by mine")
        try await theirs.git.push(at: theirs.root)
        try await mine.git.commit(message: "second, reworded again", amend: true, at: mine.root)
        let stale = await #expect(throws: GitError.self) {
            try await mine.git.push(forceWithLease: true, at: mine.root)
        }
        #expect(stale?.message.contains("stale info") == true)
        #expect(try await theirs.run("ls-remote", "origin", "refs/heads/main").hasPrefix(unseen))
    }

    @Test func pushSetsUpstreamForNewBranch() async throws {
        let (mine, _) = try await makePair()
        defer { mine.remove() }
        try await mine.git.switchBranch("feature", create: true, at: mine.root)
        try await mine.commit("feature work")
        // No upstream yet, and nothing says where the branch should go.
        await #expect(throws: GitError.self) { try await mine.git.push(at: mine.root) }
        await #expect(throws: GitError.self) { try await mine.git.push(branch: "feature", at: mine.root) }

        try await mine.git.push(remote: "origin", branch: "feature", setUpstream: true, at: mine.root)
        let feature = try #require(try await mine.git.branches(at: mine.root).first { $0.name == "feature" })
        #expect(feature.upstream == "origin/feature" && feature.ahead == 0)
        try await mine.commit("more feature work")
        try await mine.git.push(at: mine.root)
        #expect(try await mine.run("rev-parse", "origin/feature") == (try await mine.run("rev-parse", "HEAD")))
    }
}
