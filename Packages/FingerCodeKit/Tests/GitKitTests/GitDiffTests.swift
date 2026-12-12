import Foundation
import Testing

@testable import GitKit

@Suite struct GitDiffParserTests {
    private func parse(_ lines: [String]) -> GitDiff {
        GitDiff.parse(Data((lines.joined(separator: "\n") + "\n").utf8))
    }

    @Test func parsesModificationWithTwoHunks() throws {
        let diff = parse([
            "diff --git a/src/main.swift b/src/main.swift",
            "index 1111111..2222222 100644",
            "--- a/src/main.swift",
            "+++ b/src/main.swift",
            "@@ -1,3 +1,4 @@ import Foundation",
            " one",
            "+inserted",
            " two",
            " three",
            "@@ -10 +11,0 @@ func main() {",
            "-gone",
        ])
        let file = try #require(diff.files.first)
        #expect(diff.files.count == 1)
        #expect(file.oldPath == "src/main.swift" && file.newPath == "src/main.swift")
        #expect(file.status == .modified && !file.isBinary)
        #expect(file.oldMode == "100644" && file.newMode == "100644")
        #expect(file.hunks.count == 2)
        #expect(file.hunks[0].header == "@@ -1,3 +1,4 @@ import Foundation")
        #expect(file.hunks[0].oldStart == 1 && file.hunks[0].oldCount == 3)
        #expect(file.hunks[0].newStart == 1 && file.hunks[0].newCount == 4)
        #expect(file.hunks[0].rendered == [" one", "+inserted", " two", " three"])
        // A count left out of the header means a single line.
        #expect(file.hunks[1].oldStart == 10 && file.hunks[1].oldCount == 1)
        #expect(file.hunks[1].newStart == 11 && file.hunks[1].newCount == 0)
        #expect(file.hunks[1].rendered == ["-gone"])
    }

    @Test func parsesAddedDeletedAndModeChangedFiles() {
        let diff = parse([
            "diff --git a/new.txt b/new.txt",
            "new file mode 100755",
            "index 0000000..1111111",
            "--- /dev/null",
            "+++ b/new.txt",
            "@@ -0,0 +1 @@",
            "+hello",
            "diff --git a/old.txt b/old.txt",
            "deleted file mode 100644",
            "index 1111111..0000000",
            "--- a/old.txt",
            "+++ /dev/null",
            "@@ -1 +0,0 @@",
            "-bye",
            "diff --git a/script.sh b/script.sh",
            "old mode 100644",
            "new mode 100755",
            "diff --git a/empty file.txt b/empty file.txt",
            "new file mode 100644",
            "index 0000000..e69de29",
        ])
        #expect(diff.files.map(\.status) == [.added, .deleted, .modified, .added])
        #expect(diff.files.map(\.oldPath) == [nil, "old.txt", "script.sh", nil])
        #expect(diff.files.map(\.newPath) == ["new.txt", nil, "script.sh", "empty file.txt"])
        #expect(diff.files.map(\.oldMode) == [nil, "100644", "100644", nil])
        #expect(diff.files.map(\.newMode) == ["100755", nil, "100755", "100644"])
        #expect(diff.files.map(\.hunks.count) == [1, 1, 0, 0])
        #expect(diff.files.map(\.path) == ["new.txt", "old.txt", "script.sh", "empty file.txt"])
    }

    @Test func parsesRenamesCopiesAndBinaryFiles() {
        let diff = parse([
            "diff --git a/old name.txt b/new name.txt",
            "similarity index 90%",
            "rename from old name.txt",
            "rename to new name.txt",
            "index 1111111..2222222 100644",
            "--- a/old name.txt\t",
            "+++ b/new name.txt\t",
            "@@ -1 +1 @@",
            "-a",
            "+b",
            "diff --git a/pure.txt b/moved/pure.txt",
            "similarity index 100%",
            "rename from pure.txt",
            "rename to moved/pure.txt",
            "diff --git a/original.txt b/duplicate.txt",
            "similarity index 100%",
            "copy from original.txt",
            "copy to duplicate.txt",
            "diff --git a/image.png b/image.png",
            "index 1111111..2222222 100644",
            "Binary files a/image.png and b/image.png differ",
            "diff --git a/blob.bin b/blob.bin",
            "new file mode 100644",
            "index 0000000..3333333",
            "GIT binary patch",
            "literal 4",
            "LcmZQzU|?VY00IC2",
            "",
            "literal 0",
            "HcmV?d00001",
            "",
        ])
        #expect(diff.files.map(\.status) == [.renamed, .renamed, .copied, .modified, .added])
        #expect(diff.files.map(\.oldPath) == ["old name.txt", "pure.txt", "original.txt", "image.png", nil])
        #expect(
            diff.files.map(\.newPath) == ["new name.txt", "moved/pure.txt", "duplicate.txt", "image.png", "blob.bin"])
        #expect(diff.files.map(\.isBinary) == [false, false, false, true, true])
        #expect(diff.files.map(\.hunks.count) == [1, 0, 0, 0, 0])
    }

    @Test func parsesMissingNewlineMarkers() throws {
        let diff = parse([
            "diff --git a/f b/f",
            "--- a/f",
            "+++ b/f",
            "@@ -1,2 +1,2 @@",
            " keep",
            "-old end",
            "\\ No newline at end of file",
            "+new end",
            "\\ No newline at end of file",
            "diff --git a/g b/g",
            "--- a/g",
            "+++ b/g",
            "@@ -1 +1 @@",
            "-x",
            "+y",
        ])
        let hunk = try #require(diff.files.first?.hunks.first)
        #expect(hunk.lines.map(\.kind) == [.context, .removed, .noNewline, .added, .noNewline])
        #expect(hunk.lines[2].text == "No newline at end of file")
        // The trailing marker belongs to the first file; the second file still starts where it should.
        #expect(diff.files.count == 2)
        #expect(diff.files[1].path == "g")
    }

    @Test func parsesQuotedAndUnusualPaths() {
        let diff = parse([
            #"diff --git "a/tab\there.txt" "b/tab\there.txt""#,
            "index 1111111..2222222 100644",
            #"--- "a/tab\there.txt""#,
            #"+++ "b/tab\there.txt""#,
            "@@ -1 +1 @@",
            "-a",
            "+b",
            #"diff --git "a/caf\303\251 \"quoted\".txt" "b/caf\303\251 \"quoted\".txt""#,
            "old mode 100644",
            "new mode 100755",
            "diff --git a/zażółć gęślą/jaźń 🎸.txt b/zażółć gęślą/jaźń 🎸.txt",
            "old mode 100644",
            "new mode 100755",
            #"diff --git "a/back\\slash" "b/renamed\nnewline""#,
            "similarity index 100%",
            #"rename from "back\\slash""#,
            #"rename to "renamed\nnewline""#,
            "diff --git a/a b/c b/a b/c",
            "old mode 100644",
            "new mode 100755",
        ])
        #expect(
            diff.files.map(\.newPath) == [
                "tab\there.txt", "café \"quoted\".txt", "zażółć gęślą/jaźń 🎸.txt", "renamed\nnewline", "a b/c",
            ])
        #expect(
            diff.files.map(\.oldPath) == [
                "tab\there.txt", "café \"quoted\".txt", "zażółć gęślą/jaźń 🎸.txt", "back\\slash", "a b/c",
            ])
    }

    @Test func contentThatLooksLikeHeadersStaysContent() throws {
        let diff = parse([
            "diff --git a/notes.md b/notes.md",
            "--- a/notes.md",
            "+++ b/notes.md",
            "@@ -1,4 +1,4 @@",
            "--- a/decoy",
            "+++ b/decoy",
            "-diff --git a/x b/x",
            "+@@ -1 +1 @@",
            " ",
            "",
            "diff --git a/next b/next",
            "--- a/next",
            "+++ b/next",
            "@@ -1 +1 @@",
            "-1",
            "+2",
        ])
        #expect(diff.files.map(\.path) == ["notes.md", "next"])
        let hunk = try #require(diff.files.first?.hunks.first)
        #expect(hunk.rendered == ["--- a/decoy", "+++ b/decoy", "-diff --git a/x b/x", "+@@ -1 +1 @@", " ", " "])
    }

    @Test func keepsCarriageReturnsAndFlagsInvalidText() throws {
        var data = Data("diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -1,2 +1,2 @@\n one\r\n-two\r\n+TWO\r\n".utf8)
        var diff = GitDiff.parse(data)
        #expect(diff.files.first?.hunks.first?.rendered == [" one\r", "-two\r", "+TWO\r"])
        #expect(diff.files.first?.hasUndecodableText == false)

        data =
            Data("diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -1 +1 @@\n-caf".utf8) + Data([0xE9, 0x0A])
            + Data("+cafe\n".utf8)
        diff = GitDiff.parse(data)
        let file = try #require(diff.files.first)
        #expect(file.hasUndecodableText)
        #expect(file.hunks.first?.rendered == ["-caf\u{FFFD}", "+cafe"])
        #expect(file.patch(for: try #require(file.hunks.first), reverse: false) == nil)
    }

    @Test func combinedDiffOfUnmergedFileHasNoHunks() {
        let diff = parse([
            "diff --cc conflicted file.txt",
            "index 1111111,2222222..0000000",
            "--- a/conflicted file.txt",
            "+++ b/conflicted file.txt",
            "@@@ -1,1 -1,1 +1,5 @@@",
            "++<<<<<<< HEAD",
            " +ours",
            "++=======",
            "+ theirs",
            "++>>>>>>> feature",
            "diff --git a/clean.txt b/clean.txt",
            "--- a/clean.txt",
            "+++ b/clean.txt",
            "@@ -1 +1 @@",
            "-1",
            "+2",
        ])
        #expect(diff.files.map(\.path) == ["conflicted file.txt", "clean.txt"])
        #expect(diff.files.map(\.status) == [.unmerged, .modified])
        #expect(diff.files.map(\.hunks.count) == [0, 1])
    }

    @Test func emptyAndForeignInputYieldNoFiles() {
        #expect(GitDiff.parse(Data()).files.isEmpty)
        #expect(parse(["warning: something", "* Unmerged path x"]).files.isEmpty)
    }
}

@Suite struct GitDiffCommandTests {
    @Test func diffsWorkTreeIndexAndRevisions() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let first = try await repository.commit("first", files: ["a.txt": "1\n2\n3\n", "b.txt": "b\n"])
        try repository.write("1\n2\n3\nstaged\n", to: "a.txt")
        try await repository.run("add", "a.txt")
        try repository.write("1\n2\n3\nstaged\nunstaged\n", to: "a.txt")
        try repository.write("B\n", to: "b.txt")
        let git = repository.git

        let workTree = try await git.diff(.workTree, at: repository.root)
        #expect(workTree.files.map(\.path) == ["a.txt", "b.txt"])
        #expect(workTree.files[0].hunks[0].rendered == [" 2", " 3", " staged", "+unstaged"])

        let index = try await git.diff(.index, at: repository.root)
        #expect(index.files.map(\.path) == ["a.txt"])
        #expect(index.files[0].hunks[0].rendered == [" 1", " 2", " 3", "+staged"])

        // One path limits the diff to a single file; context is adjustable.
        let single = try await git.diff(.workTree, paths: ["b.txt"], contextLines: 0, at: repository.root)
        #expect(single.files.map(\.path) == ["b.txt"])
        #expect(single.files[0].hunks[0].rendered == ["-b", "+B"])

        let second = try await repository.commit("second")
        let between = try await git.diff(.revisions(from: first, to: second), at: repository.root)
        #expect(between.files.map(\.path) == ["a.txt", "b.txt"])
        #expect(try await git.diff(.revisions(from: second, to: second), at: repository.root).files.isEmpty)
    }

    @Test func mergeBaseDiffIgnoresWhatTheOtherSideDid() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("base", files: ["shared.txt": "base\n"])
        try await repository.run("switch", "--quiet", "--create", "feature")
        try await repository.commit("feature", files: ["feature.txt": "feature\n"])
        try await repository.run("switch", "--quiet", "main")
        try await repository.commit("main", files: ["main.txt": "main\n"])

        let direct = try await repository.git.diff(.revisions(from: "main", to: "feature"), at: repository.root)
        #expect(Set(direct.files.map(\.path)) == ["feature.txt", "main.txt"])
        let sinceFork = try await repository.git.diff(.sinceMergeBase(from: "main", to: "feature"), at: repository.root)
        #expect(sinceFork.files.map(\.path) == ["feature.txt"])
        #expect(sinceFork.files[0].status == .added)
    }

    @Test func diffsBeforeTheFirstCommit() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try repository.write("hello\n", to: "new.txt")
        try await repository.run("add", "new.txt")
        let diff = try await repository.git.diff(.index, at: repository.root)
        #expect(diff.files.map(\.status) == [.added])
        #expect(diff.files[0].hunks[0].rendered == ["+hello"])
    }

    @Test func reportsRenamesBinaryFilesAndMissingNewlines() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let body = (1...20).map { "line \($0)\n" }.joined()
        try await repository.commit("first", files: ["old name.txt": body, "end.txt": "a\nb", "gone.txt": "x\n"])
        try Data([0, 1, 2, 3, 0xFF]).write(to: repository.root.appendingPathComponent("image.bin"))
        try await repository.run("mv", "old name.txt", "new name.txt")
        try repository.write(body + "added\n", to: "new name.txt")
        try repository.write("a\nB", to: "end.txt")
        try await repository.run("rm", "--quiet", "gone.txt")
        try await repository.run("add", "--all")

        let diff = try await repository.git.diff(.index, at: repository.root)
        let files = Dictionary(uniqueKeysWithValues: diff.files.map { ($0.path, $0) })
        #expect(Set(files.keys) == ["new name.txt", "end.txt", "gone.txt", "image.bin"])
        #expect(files["new name.txt"]?.status == .renamed)
        #expect(files["new name.txt"]?.oldPath == "old name.txt")
        #expect(files["new name.txt"]?.hunks.first?.rendered.last == "+added")
        #expect(files["image.bin"]?.isBinary == true && files["image.bin"]?.status == .added)
        #expect(files["image.bin"]?.hunks.isEmpty == true)
        #expect(files["gone.txt"]?.status == .deleted && files["gone.txt"]?.newPath == nil)
        let expected = [
            " a", "-b", "\\ No newline at end of file", "+B", "\\ No newline at end of file",
        ]
        #expect(files["end.txt"]?.hunks.first?.rendered == expected)
    }

    @Test func handlesUnusualPathsAndPathspecCharacters() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let paths = [
            "zażółć gęślą/jaźń 🎸.txt", "with \"quotes\".txt", "tab\there.txt", "*.txt", ":colon.txt", "plain.txt",
        ]
        try await repository.commit("first", files: Dictionary(uniqueKeysWithValues: paths.map { ($0, "old\n") }))
        for path in paths { try repository.write("new\n", to: path) }

        let diff = try await repository.git.diff(.workTree, at: repository.root)
        #expect(Set(diff.files.map(\.path)) == Set(paths))
        #expect(diff.files.allSatisfy { $0.oldPath == $0.newPath && $0.hunks.first?.rendered == ["-old", "+new"] })

        // A path is a path: `*.txt` names one file here, it is not a pattern.
        let literal = try await repository.git.diff(.workTree, paths: ["*.txt"], at: repository.root)
        #expect(literal.files.map(\.path) == ["*.txt"])
        let directory = try await repository.git.diff(.workTree, paths: ["zażółć gęślą"], at: repository.root)
        #expect(directory.files.map(\.path) == ["zażółć gęślą/jaźń 🎸.txt"])
    }

    @Test func outputDoesNotDependOnDiffConfiguration() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["dir/a.txt": "old\n"])
        try repository.write("new\n", to: "dir/a.txt")
        for (key, value) in [
            ("diff.noprefix", "true"), ("diff.mnemonicPrefix", "true"), ("color.ui", "always"), ("diff.context", "0"),
            ("core.quotePath", "true"), ("diff.external", "/usr/bin/false"), ("diff.renames", "false"),
        ] {
            try await repository.run("config", key, value)
        }
        let diff = try await repository.git.diff(.workTree, at: repository.root.appendingPathComponent("dir"))
        #expect(diff.files.map(\.path) == ["dir/a.txt"])
        #expect(diff.files[0].hunks[0].rendered == ["-old", "+new"])
    }

    @Test func unmergedFileIsReportedWithoutHunks() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("base", files: ["f.txt": "base\n"])
        try await repository.run("switch", "--quiet", "--create", "feature")
        try await repository.commit("feature", files: ["f.txt": "feature\n"])
        try await repository.run("switch", "--quiet", "main")
        try await repository.commit("main", files: ["f.txt": "main\n"])
        _ = try await repository.git.merge("feature", at: repository.root)

        let diff = try await repository.git.diff(.workTree, at: repository.root)
        #expect(diff.files.map(\.path) == ["f.txt"])
        #expect(diff.files[0].status == .unmerged && diff.files[0].hunks.isEmpty)
    }
}
