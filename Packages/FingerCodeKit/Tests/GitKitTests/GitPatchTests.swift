import Foundation
import Testing

@testable import GitKit

/// Staging, unstaging and discarding hunks and single lines, checked against the resulting file contents.
@Suite struct GitPatchTests {
    static let base = "one\ntwo\nthree\nfour\nfive\n"
    static let edited = "one\nTWO\nthree\ninserted\nfour\nfive\nsix\n"

    /// A repository with `file.txt` committed as `base` and edited to `edited` in the work tree.
    private func makeEditedRepository(path: String = "file.txt") async throws -> TestRepository {
        let repository = try await TestRepository.make()
        try await repository.commit("first", files: [path: Self.base])
        try repository.write(Self.edited, to: path)
        return repository
    }

    private func onlyHunk(
        _ scope: GitDiffScope, in repository: TestRepository
    ) async throws -> (file: GitDiff.FileDiff, hunk: GitDiff.Hunk) {
        let diff = try await repository.git.diff(scope, at: repository.root)
        let file = try #require(diff.files.first)
        #expect(diff.files.count == 1 && file.hunks.count == 1)
        return (file, try #require(file.hunks.first))
    }

    @Test func stagesWholeHunk() async throws {
        let repository = try await makeEditedRepository()
        defer { repository.remove() }
        let (file, hunk) = try await onlyHunk(.workTree, in: repository)
        #expect(hunk.rendered == [" one", "-two", "+TWO", " three", "+inserted", " four", " five", "+six"])
        try await repository.git.stageHunk(hunk, of: file, at: repository.root)
        #expect(try await repository.indexContent(of: "file.txt") == Self.edited)
        #expect(try repository.read("file.txt") == Self.edited)
        #expect(try await repository.git.diff(.workTree, at: repository.root).files.isEmpty)
    }

    @Test(arguments: [
        (["+inserted"], "one\ntwo\nthree\ninserted\nfour\nfive\n"),
        (["-two", "+TWO"], "one\nTWO\nthree\nfour\nfive\n"),
        (["+TWO"], "one\ntwo\nTWO\nthree\nfour\nfive\n"),
        (["-two"], "one\nthree\nfour\nfive\n"),
        (["+six"], "one\ntwo\nthree\nfour\nfive\nsix\n"),
        (["-two", "+six"], "one\nthree\nfour\nfive\nsix\n"),
        (["-two", "+TWO", "+inserted", "+six"], edited),
    ])
    func stagesChosenLines(markers: [String], expectedIndex: String) async throws {
        let repository = try await makeEditedRepository()
        defer { repository.remove() }
        let (file, hunk) = try await onlyHunk(.workTree, in: repository)
        var lines = IndexSet()
        for marker in markers { lines.formUnion(try hunk.indices(of: marker)) }
        try await repository.git.stageHunk(hunk, of: file, lines: lines, at: repository.root)
        #expect(try await repository.indexContent(of: "file.txt") == expectedIndex)
        // Staging never touches the work tree.
        #expect(try repository.read("file.txt") == Self.edited)
    }

    @Test(arguments: [
        (["+six"], "one\nTWO\nthree\ninserted\nfour\nfive\n"),
        (["-two"], "one\ntwo\nTWO\nthree\ninserted\nfour\nfive\nsix\n"),
        (["+TWO"], "one\nthree\ninserted\nfour\nfive\nsix\n"),
        (["-two", "+TWO"], "one\ntwo\nthree\ninserted\nfour\nfive\nsix\n"),
        (["+inserted", "+six"], "one\nTWO\nthree\nfour\nfive\n"),
        (["-two", "+TWO", "+inserted", "+six"], base),
    ])
    func unstagesChosenLines(markers: [String], expectedIndex: String) async throws {
        let repository = try await makeEditedRepository()
        defer { repository.remove() }
        try await repository.run("add", "file.txt")
        let (file, hunk) = try await onlyHunk(.index, in: repository)
        var lines = IndexSet()
        for marker in markers { lines.formUnion(try hunk.indices(of: marker)) }
        try await repository.git.unstageHunk(hunk, of: file, lines: lines, at: repository.root)
        #expect(try await repository.indexContent(of: "file.txt") == expectedIndex)
        #expect(try repository.read("file.txt") == Self.edited)
    }

    @Test(arguments: [
        (["+inserted"], "one\nTWO\nthree\nfour\nfive\nsix\n"),
        (["-two"], "one\ntwo\nTWO\nthree\ninserted\nfour\nfive\nsix\n"),
        (["-two", "+TWO"], "one\ntwo\nthree\ninserted\nfour\nfive\nsix\n"),
        (["-two", "+TWO", "+inserted", "+six"], base),
    ])
    func discardsChosenLines(markers: [String], expectedWorkTree: String) async throws {
        let repository = try await makeEditedRepository()
        defer { repository.remove() }
        let (file, hunk) = try await onlyHunk(.workTree, in: repository)
        var lines = IndexSet()
        for marker in markers { lines.formUnion(try hunk.indices(of: marker)) }
        try await repository.git.discardHunk(hunk, of: file, lines: lines, at: repository.root)
        #expect(try repository.read("file.txt") == expectedWorkTree)
        // Discarding never touches the index.
        #expect(try await repository.indexContent(of: "file.txt") == Self.base)
    }

    @Test func lineStagingMatchesAHandEditedPatch() async throws {
        // What `git add -p` applies after its `e` command, with the hunk trimmed to the insertion alone.
        let handEdited = """
            diff --git a/file.txt b/file.txt
            --- a/file.txt
            +++ b/file.txt
            @@ -1,5 +1,6 @@
             one
             two
             three
            +inserted
             four
             five

            """
        let repository = try await makeEditedRepository()
        defer { repository.remove() }
        let (file, hunk) = try await onlyHunk(.workTree, in: repository)
        #expect(file.patch(for: hunk, selecting: try hunk.indices(of: "+inserted"), reverse: false) == handEdited)

        try await repository.git.applyPatch(handEdited, cached: true, reverse: false, at: repository.root)
        let byHand = try await repository.indexContent(of: "file.txt")
        try await repository.run("reset", "--quiet")
        try await repository.git.stageHunk(
            hunk, of: file, lines: try hunk.indices(of: "+inserted"), at: repository.root)
        #expect(try await repository.indexContent(of: "file.txt") == byHand)
    }

    @Test func selectionWithoutChangesIsRejected() async throws {
        let repository = try await makeEditedRepository()
        defer { repository.remove() }
        let (file, hunk) = try await onlyHunk(.workTree, in: repository)
        #expect(file.patch(for: hunk, selecting: IndexSet(), reverse: false) == nil)
        #expect(file.patch(for: hunk, selecting: IndexSet(integer: 0), reverse: true) == nil)
        await #expect(throws: GitError.self) {
            try await repository.git.stageHunk(hunk, of: file, lines: IndexSet(integer: 0), at: repository.root)
        }
        #expect(try await repository.indexContent(of: "file.txt") == Self.base)
    }

    @Test func stagesAndUnstagesOneOfSeveralHunks() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let original = (1...30).map { "line \($0)" }
        var changed = original
        changed[1] = "SECOND"
        changed.insert("extra", at: 15)
        changed[28] = "NEAR END"
        try await repository.commit("first", files: ["f.txt": original.joined(separator: "\n") + "\n"])
        try repository.write(changed.joined(separator: "\n") + "\n", to: "f.txt")

        var file = try #require(try await repository.git.diff(.workTree, at: repository.root).files.first)
        #expect(file.hunks.count == 3)
        try await repository.git.stageHunk(file.hunks[2], of: file, at: repository.root)
        try await repository.git.stageHunk(file.hunks[1], of: file, at: repository.root)
        var expected = original
        expected.insert("extra", at: 15)
        expected[28] = "NEAR END"
        #expect(try await repository.indexContent(of: "f.txt") == expected.joined(separator: "\n") + "\n")

        // Unstage the middle hunk again while the last one stays staged.
        file = try #require(try await repository.git.diff(.index, at: repository.root).files.first)
        #expect(file.hunks.count == 2)
        try await repository.git.unstageHunk(file.hunks[0], of: file, at: repository.root)
        expected = original
        expected[27] = "NEAR END"
        #expect(try await repository.indexContent(of: "f.txt") == expected.joined(separator: "\n") + "\n")

        // Discard the first hunk in the work tree; the other edits remain.
        file = try #require(try await repository.git.diff(.workTree, at: repository.root).files.first)
        try await repository.git.discardHunk(file.hunks[0], of: file, at: repository.root)
        changed[1] = "line 2"
        #expect(try repository.read("f.txt") == changed.joined(separator: "\n") + "\n")
    }

    @Test func worksFromASubdirectoryAndWithUnusualPaths() async throws {
        let path = "zażółć gęślą/it's \"quoted\" 🎸.txt"
        let repository = try await makeEditedRepository(path: path)
        defer { repository.remove() }
        let subdirectory = repository.root.appendingPathComponent("zażółć gęślą")
        let (file, hunk) = try await onlyHunk(.workTree, in: repository)
        try await repository.git.stageHunk(hunk, of: file, lines: try hunk.indices(of: "+six"), at: subdirectory)
        // Git keeps a name with an emoji in the decomposed form the file system reported, so the path to ask
        // for is the one the diff gave, not the literal above.
        #expect(try await repository.indexContent(of: file.path) == Self.base + "six\n")
        try await repository.git.discardHunk(hunk, of: file, lines: try hunk.indices(of: "+inserted"), at: subdirectory)
        #expect(try repository.read(path) == "one\nTWO\nthree\nfour\nfive\nsix\n")
    }

    @Test func keepsWindowsLineEndings() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["crlf.txt": "one\r\ntwo\r\nthree\r\n"])
        try repository.write("one\r\nTWO\r\nthree\r\nfour\r\n", to: "crlf.txt")
        let (file, hunk) = try await onlyHunk(.workTree, in: repository)
        try await repository.git.stageHunk(hunk, of: file, lines: try hunk.indices(of: "+four\r"), at: repository.root)
        #expect(try await repository.indexContent(of: "crlf.txt") == "one\r\ntwo\r\nthree\r\nfour\r\n")
    }
}

/// The cases where a patch creates or deletes a file, or the file does not end in a newline.
@Suite struct GitPatchEdgeCaseTests {
    private func onlyHunk(
        _ scope: GitDiffScope, in repository: TestRepository
    ) async throws -> (file: GitDiff.FileDiff, hunk: GitDiff.Hunk) {
        let file = try #require(try await repository.git.diff(scope, at: repository.root).files.first)
        return (file, try #require(file.hunks.first))
    }

    private func trackedFiles(_ repository: TestRepository) async throws -> [String] {
        try await repository.run("ls-files").split(separator: "\n").map(String.init)
    }

    @Test func unstagesNewFileWhollyOrInPart() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["kept.txt": "k\n"])
        try repository.write("a\nb\nc\n", to: "new file.txt")
        try await repository.run("add", "--all")

        var (file, hunk) = try await onlyHunk(.index, in: repository)
        #expect(file.status == .added)
        try await repository.git.unstageHunk(hunk, of: file, lines: try hunk.indices(of: "+b"), at: repository.root)
        #expect(try await repository.indexContent(of: "new file.txt") == "a\nc\n")

        (file, hunk) = try await onlyHunk(.index, in: repository)
        try await repository.git.unstageHunk(hunk, of: file, at: repository.root)
        #expect(try await trackedFiles(repository) == ["kept.txt"])
        #expect(try repository.read("new file.txt") == "a\nb\nc\n")
    }

    @Test func stagesDeletionWhollyOrInPart() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["kept.txt": "k\n", "doomed.txt": "a\nb\nc\n"])
        try FileManager.default.removeItem(at: repository.root.appendingPathComponent("doomed.txt"))

        let (file, hunk) = try await onlyHunk(.workTree, in: repository)
        #expect(file.status == .deleted)
        try await repository.git.stageHunk(hunk, of: file, lines: try hunk.indices(of: "-a", "-c"), at: repository.root)
        #expect(try await repository.indexContent(of: "doomed.txt") == "b\n")

        try await repository.run("reset", "--quiet")
        try await repository.git.stageHunk(hunk, of: file, at: repository.root)
        #expect(try await trackedFiles(repository) == ["kept.txt"])
    }

    @Test func discardingADeletionRestoresTheFile() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["doomed.txt": "a\nb\nc\n"])
        try FileManager.default.removeItem(at: repository.root.appendingPathComponent("doomed.txt"))
        let (file, hunk) = try await onlyHunk(.workTree, in: repository)

        // Bringing back two of the three deleted lines recreates the file with just those.
        try await repository.git.discardHunk(
            hunk, of: file, lines: try hunk.indices(of: "-a", "-b"), at: repository.root)
        #expect(try repository.read("doomed.txt") == "a\nb\n")

        try FileManager.default.removeItem(at: repository.root.appendingPathComponent("doomed.txt"))
        try await repository.git.discardHunk(hunk, of: file, at: repository.root)
        #expect(try repository.read("doomed.txt") == "a\nb\nc\n")
    }

    @Test func unstagesHunkOfRenamedFile() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let body = (1...12).map { "line \($0)\n" }.joined()
        try await repository.commit("first", files: ["old.txt": body])
        try await repository.run("mv", "old.txt", "new.txt")
        try repository.write(body + "tail\n", to: "new.txt")
        try await repository.run("add", "--all")

        let (file, hunk) = try await onlyHunk(.index, in: repository)
        #expect(file.status == .renamed)
        try await repository.git.unstageHunk(hunk, of: file, at: repository.root)
        // The rename stays staged; only the content change left the index.
        #expect(try await repository.indexContent(of: "new.txt") == body)
        #expect(try await trackedFiles(repository) == ["new.txt"])
    }

    @Test func stagesLinesAroundAMissingFinalNewline() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["f.txt": "a\nb"])
        try repository.write("a\nb\nc", to: "f.txt")
        var (file, hunk) = try await onlyHunk(.workTree, in: repository)
        #expect(
            hunk.rendered == [
                " a", "-b", "\\ No newline at end of file", "+b", "+c", "\\ No newline at end of file",
            ])

        // Appending `c` forces `b` to gain its newline, even though only `c` was chosen.
        try await repository.git.stageHunk(hunk, of: file, lines: try hunk.indices(of: "+c"), at: repository.root)
        #expect(try await repository.indexContent(of: "f.txt") == "a\nb\nc")

        // Choosing only the terminated `b` gives the file its final newline and nothing else.
        try await repository.run("reset", "--quiet")
        try await repository.git.stageHunk(hunk, of: file, lines: try hunk.indices(of: "-b", "+b"), at: repository.root)
        #expect(try await repository.indexContent(of: "f.txt") == "a\nb\n")

        try await repository.run("reset", "--quiet")
        (file, hunk) = try await onlyHunk(.workTree, in: repository)
        try await repository.git.stageHunk(hunk, of: file, at: repository.root)
        #expect(try await repository.indexContent(of: "f.txt") == "a\nb\nc")
    }

    @Test func unstagesAndDiscardsLinesAroundAMissingFinalNewline() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["f.txt": "a\nb"])
        try repository.write("a\nc", to: "f.txt")
        try await repository.run("add", "f.txt")
        var (file, hunk) = try await onlyHunk(.index, in: repository)
        #expect(
            hunk.rendered == [" a", "-b", "\\ No newline at end of file", "+c", "\\ No newline at end of file"])

        // Taking back the removal of `b` while `c` stays: `b` returns in front of it, now terminated.
        try await repository.git.unstageHunk(hunk, of: file, lines: try hunk.indices(of: "-b"), at: repository.root)
        #expect(try await repository.indexContent(of: "f.txt") == "a\nb\nc")

        try await repository.run("add", "f.txt")
        (file, hunk) = try await onlyHunk(.index, in: repository)
        try await repository.git.unstageHunk(hunk, of: file, lines: try hunk.indices(of: "+c"), at: repository.root)
        #expect(try await repository.indexContent(of: "f.txt") == "a\n")

        try await repository.run("reset", "--quiet")
        (file, hunk) = try await onlyHunk(.workTree, in: repository)
        try await repository.git.discardHunk(hunk, of: file, lines: try hunk.indices(of: "-b"), at: repository.root)
        #expect(try repository.read("f.txt") == "a\nb\nc")
        (file, hunk) = try await onlyHunk(.workTree, in: repository)
        try await repository.git.discardHunk(hunk, of: file, at: repository.root)
        #expect(try repository.read("f.txt") == "a\nb")
    }
}
