import Foundation
import Testing

@testable import GitKit

@Suite struct GitStashTests {
    @Test func pushesListsAppliesAndDrops() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["a.txt": "a\n", "b.txt": "b\n"])
        let git = repository.git
        #expect(try await git.stashes(at: repository.root).isEmpty)
        #expect(try await !git.stashPush(at: repository.root))

        try repository.write("A\n", to: "a.txt")
        try repository.write("new\n", to: "untracked.txt")
        #expect(
            try await git.stashPush(message: "with: punctuation, and żółw", includeUntracked: true, at: repository.root)
        )
        #expect(try repository.read("a.txt") == "a\n" && !repository.exists("untracked.txt"))

        try repository.write("B\n", to: "b.txt")
        #expect(try await git.stashPush(at: repository.root))
        var stashes = try await git.stashes(at: repository.root)
        #expect(stashes.map(\.index) == [0, 1])
        #expect(stashes.map(\.name) == ["stash@{0}", "stash@{1}"])
        #expect(stashes[0].message.hasPrefix("WIP on main:") && stashes[0].message.hasSuffix("first"))
        #expect(stashes[1].message == "On main: with: punctuation, and żółw")
        #expect(stashes[0].commit == (try await repository.run("rev-parse", "stash@{0}")))
        #expect(abs(stashes[0].date.timeIntervalSinceNow) < 300)

        #expect(try await git.stashDiff(0, at: repository.root).files.map(\.path) == ["b.txt"])
        let older = try await git.stashDiff(1, at: repository.root)
        #expect(older.files.map(\.path) == ["a.txt"])
        #expect(older.files[0].hunks[0].rendered == ["-a", "+A"])

        try await git.stashApply(1, at: repository.root)
        #expect(try repository.read("a.txt") == "A\n" && repository.exists("untracked.txt"))
        #expect(try await git.stashes(at: repository.root).count == 2)

        try await git.stashDrop(1, at: repository.root)
        stashes = try await git.stashes(at: repository.root)
        #expect(stashes.count == 1 && stashes[0].message.hasPrefix("WIP on main:"))
        try await git.stashPop(at: repository.root)
        #expect(try repository.read("b.txt") == "B\n")
        #expect(try await git.stashes(at: repository.root).isEmpty)
        await #expect(throws: GitError.self) { try await git.stashPop(at: repository.root) }
    }

    @Test func restoresStagedChangesAsStaged() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["a.txt": "a\n"])
        try repository.write("staged\n", to: "a.txt")
        try await repository.run("add", "a.txt")
        try repository.write("staged\nunstaged\n", to: "a.txt")
        try await repository.git.stashPush(at: repository.root)
        try await repository.git.stashPop(at: repository.root)
        #expect(try await repository.indexContent(of: "a.txt") == "staged\n")
        #expect(try repository.read("a.txt") == "staged\nunstaged\n")
    }

    @Test func conflictingPopKeepsTheStash() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["a.txt": "a\n"])
        try repository.write("stashed\n", to: "a.txt")
        try await repository.git.stashPush(at: repository.root)
        try await repository.commit("second", files: ["a.txt": "committed\n"])

        await #expect(throws: GitError.self) { try await repository.git.stashPop(at: repository.root) }
        #expect(try await repository.git.stashes(at: repository.root).count == 1)
        #expect(try await repository.git.conflictedPaths(at: repository.root) == ["a.txt"])
        #expect(try await repository.git.operationState(at: repository.root) == .none)
    }

    @Test func listIgnoresDateConfiguration() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["a.txt": "a\n"])
        try await repository.run("config", "log.date", "iso")
        try repository.write("A\n", to: "a.txt")
        try await repository.git.stashPush(message: "dated", at: repository.root)
        let stashes = try await repository.git.stashes(at: repository.root)
        #expect(stashes.map(\.name) == ["stash@{0}"] && stashes[0].message == "On main: dated")
        try await repository.git.stashDrop(at: repository.root)
    }
}

@Suite struct GitSubmoduleTests {
    @Test func parsesStatusLines() {
        let text = [
            " 1111111111111111111111111111111111111111 libs/core (v1.2-3-gabc1234)",
            "-2222222222222222222222222222222222222222 libs/not cloned",
            "+3333333333333333333333333333333333333333 vendor/with (parens) (heads/main)",
            "U4444444444444444444444444444444444444444 conflicted",
            "",
        ].joined(separator: "\n")
        let submodules = GitSubmodule.parse(text)
        #expect(submodules.map(\.path) == ["libs/core", "libs/not cloned", "vendor/with (parens)", "conflicted"])
        #expect(submodules.map(\.state) == [.upToDate, .uninitialized, .modified, .conflicted])
        #expect(submodules.map(\.description) == ["v1.2-3-gabc1234", nil, "heads/main", nil])
        #expect(submodules[0].commit == "1111111111111111111111111111111111111111")
    }

    @Test func listsAndInitialisesSubmodules() async throws {
        let library = try await TestRepository.make()
        defer { library.remove() }
        let libraryCommit = try await library.commit("library", files: ["lib.txt": "lib\n"])
        let parent = library.sibling("parent")
        try FileManager.default.createDirectory(at: parent.root, withIntermediateDirectories: true)
        try await parent.run("init", "--quiet", "--initial-branch=main")
        try await parent.configureIdentity()
        #expect(try await parent.git.submodules(at: parent.root).isEmpty)
        try await parent.run("submodule", "--quiet", "add", library.root.path, "libs/core")
        try await parent.commit("add submodule")

        var submodules = try await parent.git.submodules(at: parent.root)
        #expect(submodules.map(\.path) == ["libs/core"])
        #expect(submodules[0].state == .upToDate && submodules[0].commit == libraryCommit)

        // A fresh clone knows the submodule but has not fetched it.
        let clone = try await parent.clone(parent.root, as: "clone")
        submodules = try await clone.git.submodules(at: clone.root)
        #expect(submodules.map(\.state) == [.uninitialized])
        #expect(!clone.exists("libs/core/lib.txt"))
        try await clone.git.updateSubmodules(at: clone.root)
        submodules = try await clone.git.submodules(recursive: true, at: clone.root)
        #expect(submodules.map(\.state) == [.upToDate] && submodules[0].commit == libraryCommit)
        #expect(try clone.read("libs/core/lib.txt") == "lib\n")

        // Moving the submodule's HEAD away from the recorded commit shows as modified.
        let inner = clone.sibling("clone/libs/core")
        try await inner.configureIdentity()
        try await inner.commit("local change")
        #expect(try await clone.git.submodules(at: clone.root).map(\.state) == [.modified])
    }
}
