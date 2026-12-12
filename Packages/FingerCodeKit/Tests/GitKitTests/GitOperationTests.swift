import Foundation
import Testing

@testable import GitKit

@Suite struct GitOperationTests {
    /// `main` and `feature` both changed `f.txt` after `base`, so combining them conflicts.
    private func makeConflict() async throws -> TestRepository {
        let repository = try await TestRepository.make()
        try await repository.commit("base", files: ["f.txt": "base\n", "untouched.txt": "u\n"])
        try await repository.run("switch", "--quiet", "--create", "feature")
        try await repository.commit("feature change", files: ["f.txt": "feature\n", "feature only.txt": "f\n"])
        try await repository.run("switch", "--quiet", "main")
        try await repository.commit("main change", files: ["f.txt": "main\n"])
        return repository
    }

    private func expectStopped(
        _ outcome: GitOperationOutcome, in state: GitOperationState, mentioning text: String
    ) {
        guard case .stopped(let actual, let message) = outcome else {
            Issue.record("expected a stop in \(state), got \(outcome)")
            return
        }
        #expect(actual == state)
        #expect(message.contains(text), "\(message)")
    }

    @Test func cleanMergesComplete() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("base")
        try await repository.run("switch", "--quiet", "--create", "feature")
        let tip = try await repository.commit("feature", files: ["feature.txt": "f\n"])
        try await repository.run("switch", "--quiet", "main")
        let git = repository.git

        #expect(try await git.operationState(at: repository.root) == .none)
        #expect(try await git.merge("feature", at: repository.root) == .completed)
        #expect(try await repository.run("rev-parse", "HEAD") == tip)  // fast-forward

        try await repository.run("reset", "--quiet", "--hard", "HEAD~1")
        #expect(try await git.merge("feature", noFastForward: true, at: repository.root) == .completed)
        let head = try #require(try await git.log(GitLogQuery(limit: 1), at: repository.root).first)
        #expect(head.parents.count == 2 && head.subject == "Merge branch 'feature'")
        await #expect(throws: GitError.self) { try await git.merge("missing", at: repository.root) }
        await #expect(throws: GitError.self) { try await git.continueOperation(at: repository.root) }
    }

    @Test func mergeConflictIsResolvedAndContinued() async throws {
        let repository = try await makeConflict()
        defer { repository.remove() }
        let git = repository.git

        expectStopped(try await git.merge("feature", at: repository.root), in: .merging, mentioning: "f.txt")
        #expect(try await git.operationState(at: repository.root) == .merging)
        #expect(try await git.conflictedPaths(at: repository.root) == ["f.txt"])
        let conflicts = try await git.conflicts(at: repository.root)
        #expect(conflicts.map(\.path) == ["f.txt"])
        #expect(conflicts[0].base == Data("base\n".utf8))
        #expect(conflicts[0].ours == Data("main\n".utf8))
        #expect(conflicts[0].theirs == Data("feature\n".utf8))
        #expect(try repository.read("f.txt").contains("<<<<<<<"))

        // Continuing with the conflict still open goes nowhere.
        expectStopped(try await git.continueOperation(at: repository.root), in: .merging, mentioning: "unmerged")

        try await git.checkoutConflictSide(.theirs, paths: ["f.txt"], at: repository.root)
        #expect(try repository.read("f.txt") == "feature\n")
        try await git.checkoutConflictSide(.ours, paths: ["f.txt"], at: repository.root)
        #expect(try repository.read("f.txt") == "main\n")
        #expect(try await git.conflictedPaths(at: repository.root) == ["f.txt"])

        try repository.write("main and feature\n", to: "f.txt")
        try await git.markResolved(paths: ["f.txt"], at: repository.root)
        #expect(try await git.conflicts(at: repository.root).isEmpty)
        #expect(try await git.continueOperation(at: repository.root) == .completed)
        #expect(try await git.operationState(at: repository.root) == .none)
        let head = try #require(try await git.log(GitLogQuery(limit: 1), at: repository.root).first)
        #expect(head.parents.count == 2 && head.subject == "Merge branch 'feature'")
        #expect(try await repository.run("show", "HEAD:f.txt") == "main and feature")
        #expect(repository.exists("feature only.txt"))
    }

    @Test func mergeIsAborted() async throws {
        let repository = try await makeConflict()
        defer { repository.remove() }
        let before = try await repository.run("rev-parse", "HEAD")
        _ = try await repository.git.merge("feature", at: repository.root)
        // A merge has no commit to skip.
        expectStopped(try await repository.git.skipOperation(at: repository.root), in: .merging, mentioning: "skip")
        try await repository.git.abortOperation(at: repository.root)
        #expect(try await repository.git.operationState(at: repository.root) == .none)
        #expect(try await repository.run("rev-parse", "HEAD") == before)
        #expect(try repository.read("f.txt") == "main\n" && !repository.exists("feature only.txt"))
        await #expect(throws: GitError.self) { try await repository.git.abortOperation(at: repository.root) }
    }

    @Test func conflictStagesReflectAddedAndDeletedSides() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("base", files: ["deleted here.txt": "base\n"])
        try await repository.run("switch", "--quiet", "--create", "feature")
        try await repository.commit("feature", files: ["deleted here.txt": "changed\n", "both added.txt": "theirs\n"])
        try await repository.run("switch", "--quiet", "main")
        try await repository.run("rm", "--quiet", "deleted here.txt")
        try await repository.commit("main", files: ["both added.txt": "ours\n"])

        _ = try await repository.git.merge("feature", at: repository.root)
        let conflicts = try await repository.git.conflicts(at: repository.root)
        let byPath = Dictionary(uniqueKeysWithValues: conflicts.map { ($0.path, $0) })
        #expect(Set(byPath.keys) == ["deleted here.txt", "both added.txt"])
        #expect(byPath["both added.txt"]?.base == nil)
        #expect(byPath["both added.txt"]?.ours == Data("ours\n".utf8))
        #expect(byPath["both added.txt"]?.theirs == Data("theirs\n".utf8))
        #expect(byPath["deleted here.txt"]?.base == Data("base\n".utf8))
        #expect(byPath["deleted here.txt"]?.ours == nil)
        #expect(byPath["deleted here.txt"]?.theirs == Data("changed\n".utf8))
    }

    @Test func rebasesCleanlyAndOntoAnotherBase() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("base")
        try await repository.run("switch", "--quiet", "--create", "feature")
        let first = try await repository.commit("feature 1", files: ["one.txt": "1\n"])
        try await repository.commit("feature 2", files: ["two.txt": "2\n"])
        try await repository.run("switch", "--quiet", "main")
        try await repository.commit("main 1", files: ["main.txt": "m\n"])
        try await repository.run("switch", "--quiet", "feature")

        #expect(try await repository.git.rebase(onto: "main", at: repository.root) == .completed)
        #expect(try await repository.subjects() == ["base", "main 1", "feature 1", "feature 2"])

        // Move only what came after "feature 1" back onto the original base.
        try await repository.run("reset", "--quiet", "--hard", "ORIG_HEAD")
        #expect(try await repository.git.rebase(onto: "main", upstream: first, at: repository.root) == .completed)
        #expect(try await repository.subjects() == ["base", "main 1", "feature 2"])
    }

    @Test func rebaseConflictIsContinuedSkippedOrAborted() async throws {
        let repository = try await makeConflict()
        defer { repository.remove() }
        let git = repository.git
        try await repository.run("switch", "--quiet", "feature")
        try await repository.commit("feature later", files: ["later.txt": "l\n"])
        let original = try await repository.run("rev-parse", "HEAD")

        expectStopped(try await git.rebase(onto: "main", at: repository.root), in: .rebasing, mentioning: "f.txt")
        #expect(try await git.operationState(at: repository.root) == .rebasing)
        // In a rebase "ours" is the branch being rebased onto.
        let conflict = try #require(try await git.conflicts(at: repository.root).first)
        #expect(conflict.ours == Data("main\n".utf8) && conflict.theirs == Data("feature\n".utf8))
        try await git.abortOperation(at: repository.root)
        #expect(try await repository.run("rev-parse", "HEAD") == original)
        #expect(try await git.operationState(at: repository.root) == .none)

        _ = try await git.rebase(onto: "main", at: repository.root)
        #expect(try await git.skipOperation(at: repository.root) == .completed)
        #expect(try await repository.subjects() == ["base", "main change", "feature later"])

        try await repository.run("reset", "--quiet", "--hard", original)
        _ = try await git.rebase(onto: "main", at: repository.root)
        try repository.write("resolved\n", to: "f.txt")
        try await git.markResolved(paths: ["f.txt"], at: repository.root)
        #expect(try await git.continueOperation(at: repository.root) == .completed)
        #expect(try await repository.subjects() == ["base", "main change", "feature change", "feature later"])
        #expect(try repository.read("f.txt") == "resolved\n")
    }

    @Test func cherryPickAndRevertConflictsAreDetected() async throws {
        let repository = try await makeConflict()
        defer { repository.remove() }
        let git = repository.git

        expectStopped(
            try await git.cherryPick(["feature"], at: repository.root), in: .cherryPicking, mentioning: "f.txt")
        #expect(try await git.operationState(at: repository.root) == .cherryPicking)
        try repository.write("picked\n", to: "f.txt")
        try await git.markResolved(paths: ["f.txt"], at: repository.root)
        #expect(try await git.continueOperation(at: repository.root) == .completed)
        #expect(try await repository.subjects() == ["base", "main change", "feature change"])

        // Reverting "main change" now conflicts, because the pick rewrote the same line.
        expectStopped(try await git.revert(["HEAD~1"], at: repository.root), in: .reverting, mentioning: "f.txt")
        #expect(try await git.operationState(at: repository.root) == .reverting)
        try await git.abortOperation(at: repository.root)
        #expect(try await git.operationState(at: repository.root) == .none)
        #expect(try repository.read("f.txt") == "picked\n")
    }

    @Test func stateIsPerWorktree() async throws {
        let repository = try await makeConflict()
        defer { repository.remove() }
        let linked = repository.sandbox.appendingPathComponent("linked")
        try await repository.git.addWorktree(
            path: linked, branch: "elsewhere", base: "main", createBranch: true, at: repository.root)

        expectStopped(try await repository.git.merge("feature", at: linked), in: .merging, mentioning: "f.txt")
        #expect(try await repository.git.operationState(at: linked) == .merging)
        #expect(try await repository.git.operationState(at: repository.root) == .none)
        #expect(try await repository.git.conflictedPaths(at: repository.root).isEmpty)
        try await repository.git.abortOperation(at: linked)
        #expect(try await repository.git.operationState(at: linked) == .none)
    }

    @Test func stateIsReadFromMarkerFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "GitKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func state(with markers: [String]) throws -> GitOperationState {
            let gitDirectory = directory.appendingPathComponent(UUID().uuidString)
            for marker in markers {
                let url = gitDirectory.appendingPathComponent(marker)
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: url)
            }
            return GitClient.operationState(inGitDirectory: gitDirectory)
        }
        #expect(try state(with: ["HEAD"]) == .none)
        #expect(try state(with: ["MERGE_HEAD"]) == .merging)
        #expect(try state(with: ["CHERRY_PICK_HEAD"]) == .cherryPicking)
        #expect(try state(with: ["REVERT_HEAD"]) == .reverting)
        #expect(try state(with: ["rebase-merge/done"]) == .rebasing)
        #expect(try state(with: ["rebase-apply/rebasing"]) == .rebasing)
        // `git am` shares the directory but is not a rebase.
        #expect(try state(with: ["rebase-apply/applying"]) == .none)
        #expect(try state(with: ["rebase-merge/done", "CHERRY_PICK_HEAD"]) == .rebasing)
    }
}
