import Foundation
import Testing

@testable import GitKit

@Suite struct GitInteractiveRebaseTests {
    /// `base` followed by commits A to E, each adding a file of its own, so any order applies cleanly.
    private func makeHistory() async throws -> (repository: TestRepository, base: String, commits: [String: String]) {
        let repository = try await TestRepository.make()
        let base = try await repository.commit("base", files: ["base.txt": "base\n"])
        var commits: [String: String] = [:]
        for name in ["A", "B", "C", "D", "E"] {
            commits[name] = try await repository.commit(
                "\(name)\n\nBody of \(name).", files: ["\(name).txt": "\(name)\n"])
        }
        return (repository, base, commits)
    }

    private func step(_ action: RebaseStep.Action, _ name: String, _ commits: [String: String]) throws -> RebaseStep {
        RebaseStep(action: action, hash: try #require(commits[name]))
    }

    private func planExists(_ repository: TestRepository) -> Bool {
        repository.exists(".git/fingercode-rebase")
    }

    @Test func squashesRewordsDropsAndReorders() async throws {
        let (repository, base, commits) = try await makeHistory()
        defer { repository.remove() }
        let steps = [
            try step(.pick, "C", commits),
            try step(.reword(newMessage: "A, reworded\n\nWith a new body and a 'quote'."), "A", commits),
            try step(.squash, "B", commits),
            try step(.drop, "D", commits),
            try step(.pick, "E", commits),
        ]
        #expect(try await repository.git.interactiveRebase(steps, onto: base, at: repository.root) == .completed)

        let log = try await repository.git.log(at: repository.root)
        #expect(log.map(\.subject) == ["E", "A, reworded", "C", "base"])
        #expect(log[1].body == "With a new body and a 'quote'.\n\nB\n\nBody of B.")
        #expect(log[2].body == "Body of C.")
        // The squashed commit carries both changes; the dropped one left nothing behind.
        let squashed = try await repository.git.commitDetails(log[1].hash, at: repository.root)
        #expect(squashed.diff.files.map(\.path) == ["A.txt", "B.txt"])
        #expect(!repository.exists("D.txt") && repository.exists("E.txt"))
        #expect(try await repository.git.operationState(at: repository.root) == .none)
        #expect(!planExists(repository))
    }

    @Test func fixupDiscardsTheMessageAndUnlistedCommitsAreDropped() async throws {
        let (repository, base, commits) = try await makeHistory()
        defer { repository.remove() }
        // Abbreviated hashes are accepted too.
        let steps = [
            RebaseStep(action: .pick, hash: String(try #require(commits["A"]).prefix(10))),
            try step(.fixup, "B", commits),
            try step(.fixup, "E", commits),
            try step(.reword(newMessage: "C renamed"), "C", commits),
        ]
        #expect(try await repository.git.interactiveRebase(steps, onto: base, at: repository.root) == .completed)
        let log = try await repository.git.log(at: repository.root)
        #expect(log.map(\.subject) == ["C renamed", "A", "base"])
        #expect(log[0].body.isEmpty && log[1].body == "Body of A.")
        #expect(repository.exists("B.txt") && repository.exists("E.txt") && !repository.exists("D.txt"))
    }

    @Test func rewritesFromTheRootCommit() async throws {
        let (repository, _, commits) = try await makeHistory()
        defer { repository.remove() }
        let root = try await repository.run("rev-list", "--max-parents=0", "HEAD")
        let steps = [
            RebaseStep(action: .reword(newMessage: "A new beginning"), hash: root),
            try step(.squash, "A", commits),
            try step(.pick, "B", commits),
        ]
        #expect(try await repository.git.interactiveRebase(steps, onto: nil, at: repository.root) == .completed)
        let log = try await repository.git.log(at: repository.root)
        #expect(log.map(\.subject) == ["B", "A new beginning"])
        #expect(log[1].parents.isEmpty && log[1].body == "A\n\nBody of A.")
    }

    @Test func rejectsImpossiblePlansBeforeTouchingAnything() async throws {
        let (repository, base, commits) = try await makeHistory()
        defer { repository.remove() }
        let head = try await repository.run("rev-parse", "HEAD")
        let git = repository.git
        await #expect(throws: GitError.self) {
            try await git.interactiveRebase([try step(.squash, "A", commits)], onto: base, at: repository.root)
        }
        await #expect(throws: GitError.self) {
            let steps = [try step(.drop, "A", commits), try step(.fixup, "B", commits)]
            return try await git.interactiveRebase(steps, onto: base, at: repository.root)
        }
        await #expect(throws: GitError.self) {
            try await git.interactiveRebase([try step(.drop, "A", commits)], onto: base, at: repository.root)
        }
        await #expect(throws: GitError.self) {
            try await git.interactiveRebase(
                [RebaseStep(action: .pick, hash: "0123456789")], onto: base, at: repository.root)
        }
        await #expect(throws: GitError.self) {
            try await git.interactiveRebase([try step(.pick, "A", commits)], onto: "missing", at: repository.root)
        }
        #expect(try await repository.run("rev-parse", "HEAD") == head)
        #expect(try await git.operationState(at: repository.root) == .none)
        #expect(!planExists(repository))
    }

    @Test func rewordsStillApplyAfterStoppingForAConflict() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let base = try await repository.commit("base", files: ["f.txt": "1\n"])
        let second = try await repository.commit("second", files: ["f.txt": "2\n"])
        let third = try await repository.commit("third", files: ["f.txt": "3\n"])
        let other = try await repository.commit("other", files: ["other.txt": "o\n"])
        let git = repository.git

        // Without "second", "third" no longer applies: it expects a line that is not there.
        let steps = [
            RebaseStep(action: .reword(newMessage: "third, on its own"), hash: third),
            RebaseStep(action: .reword(newMessage: "other, renamed"), hash: other),
            RebaseStep(action: .drop, hash: second),
        ]
        let outcome = try await git.interactiveRebase(steps, onto: base, at: repository.root)
        guard case .stopped(.rebasing, _) = outcome else {
            Issue.record("expected the rebase to stop, got \(outcome)")
            return
        }
        #expect(try await git.conflictedPaths(at: repository.root) == ["f.txt"])
        #expect(planExists(repository))

        // A different client, as after an app restart, finishes the job and still knows both new messages.
        let later = GitClient(executable: git.executable, environment: git.environment)
        try repository.write("3\n", to: "f.txt")
        try await later.markResolved(paths: ["f.txt"], at: repository.root)
        #expect(try await later.continueOperation(at: repository.root) == .completed)
        #expect(try await repository.subjects() == ["base", "third, on its own", "other, renamed"])
        #expect(!planExists(repository))
    }

    @Test func abortRestoresHistoryAndRemovesThePlan() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let base = try await repository.commit("base", files: ["f.txt": "1\n"])
        try await repository.commit("second", files: ["f.txt": "2\n"])
        let third = try await repository.commit("third", files: ["f.txt": "3\n"])

        _ = try await repository.git.interactiveRebase(
            [RebaseStep(action: .pick, hash: third)], onto: base, at: repository.root)
        #expect(try await repository.git.operationState(at: repository.root) == .rebasing)
        try await repository.git.abortOperation(at: repository.root)
        #expect(try await repository.subjects() == ["base", "second", "third"])
        #expect(!planExists(repository))
    }

    @Test func worksInLinkedWorktreeAndInPathsNeedingQuotes() async throws {
        let (repository, base, commits) = try await makeHistory()
        defer { repository.remove() }
        let linked = repository.sandbox.appendingPathComponent("it's a 'linked' tree")
        try await repository.git.addWorktree(
            path: linked, branch: "copy", base: "main", createBranch: true, at: repository.root)
        let steps = [try step(.reword(newMessage: "Only A"), "A", commits), try step(.fixup, "B", commits)]
        #expect(try await repository.git.interactiveRebase(steps, onto: base, at: linked) == .completed)
        let copy = try await repository.git.log(GitLogQuery(revision: "copy"), at: repository.root)
        #expect(copy.map(\.subject) == ["Only A", "base"])
        // The main work tree's branch is untouched.
        #expect(try await repository.subjects() == ["base", "A", "B", "C", "D", "E"])
    }
}
