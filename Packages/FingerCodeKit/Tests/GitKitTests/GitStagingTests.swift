import FingerCodeCore
import Foundation
import Testing

@testable import GitKit

@Suite struct GitStagingTests {
    private func entries(_ repository: TestRepository) async throws -> [String: GitStatus.Entry] {
        let status = try #require(await repository.git.status(at: repository.root))
        return Dictionary(uniqueKeysWithValues: status.entries.map { ($0.path, $0) })
    }

    @Test func stagesAndUnstagesPaths() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["a.txt": "a\n", "dir/b.txt": "b\n", "gone.txt": "x\n"])
        try repository.write("A\n", to: "a.txt")
        try repository.write("B\n", to: "dir/b.txt")
        try repository.write("new\n", to: "dir/new file.txt")
        try FileManager.default.removeItem(at: repository.root.appendingPathComponent("gone.txt"))
        let git = repository.git

        // A directory stages everything below it; a deleted path stages the deletion.
        try await git.stage(paths: ["dir", "gone.txt"], at: repository.root)
        var status = try await entries(repository)
        #expect(status["dir/b.txt"]?.index == "M" && status["dir/new file.txt"]?.index == "A")
        #expect(status["gone.txt"]?.index == "D")
        #expect(status["a.txt"]?.isStaged == false)

        try await git.unstage(paths: ["dir/new file.txt", "gone.txt"], at: repository.root)
        status = try await entries(repository)
        #expect(status["dir/new file.txt"]?.kind == .untracked)
        #expect(status["gone.txt"]?.isStaged == false && status["gone.txt"]?.worktree == "D")
        #expect(status["dir/b.txt"]?.isStaged == true)

        try await git.stageAll(at: repository.root)
        #expect(try await entries(repository).values.allSatisfy { $0.isStaged && !$0.isUnstaged })
        try await git.unstageAll(at: repository.root)
        #expect(try await entries(repository).values.allSatisfy { !$0.isStaged })
    }

    @Test func stagesAndUnstagesBeforeTheFirstCommit() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try repository.write("a\n", to: "a.txt")
        try repository.write("b\n", to: "b.txt")
        try await repository.git.stage(paths: ["a.txt", "b.txt"], at: repository.root)
        try await repository.git.unstage(paths: ["b.txt"], at: repository.root)
        let status = try await entries(repository)
        #expect(status["a.txt"]?.index == "A")
        #expect(status["b.txt"]?.kind == .untracked)
    }

    @Test func pathsAreLiteralAndArriveByteForByte() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        // Accented letters next to an emoji are what Foundation's `Process` would mangle on the way to git.
        let paths = ["żółw/🎸.txt", "*.txt", ":(top)odd.txt", "-dash.txt", "other.txt"]
        for path in paths { try repository.write("x\n", to: path) }
        try await repository.git.stage(paths: ["*.txt", ":(top)odd.txt", "-dash.txt", "żółw"], at: repository.root)
        let status = try await entries(repository)
        #expect(status["other.txt"]?.kind == .untracked)
        #expect(status.values.filter(\.isStaged).count == 4)

        let tracked = try await repository.git.checked(["ls-files", "-z"], in: repository.root)
        let stored = tracked.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        let turtle = try #require(stored.first { $0.hasSuffix("🎸.txt") })
        let diff = try await repository.git.diff(.index, paths: [turtle], at: repository.root)
        #expect(diff.files.map(\.path) == [turtle])
        try await repository.git.unstage(paths: [turtle], at: repository.root)
        #expect(try await repository.git.diff(.index, paths: [turtle], at: repository.root).files.isEmpty)
    }

    @Test func discardsTrackedChangesAndKeepsUntrackedFilesUnlessAsked() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["a.txt": "a\n", "dir/b.txt": "b\n", ".gitignore": "*.log\n"])
        try repository.write("staged\n", to: "a.txt")
        try await repository.run("add", "a.txt")
        try repository.write("staged\nunstaged\n", to: "a.txt")
        try repository.write("B\n", to: "dir/b.txt")
        try repository.write("new\n", to: "dir/untracked.txt")
        try repository.write("new\n", to: "loose.txt")
        try repository.write("log\n", to: "dir/build.log")
        let git = repository.git

        try await git.discardChanges(paths: ["a.txt", "dir", "loose.txt"], at: repository.root)
        // Tracked files return to their staged content, which survives.
        #expect(try repository.read("a.txt") == "staged\n")
        #expect(try await repository.indexContent(of: "a.txt") == "staged\n")
        #expect(try repository.read("dir/b.txt") == "b\n")
        #expect(repository.exists("dir/untracked.txt") && repository.exists("loose.txt"))

        try await git.discardChanges(paths: ["dir", "loose.txt"], deleteUntracked: true, at: repository.root)
        #expect(!repository.exists("dir/untracked.txt") && !repository.exists("loose.txt"))
        // Ignored files are nobody's to delete.
        #expect(repository.exists("dir/build.log"))
    }

    @Test func commitsAmendsAndSignsOff() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let git = repository.git
        #expect(try await git.lastCommitMessage(at: repository.root) == nil)
        #expect(try await !git.hasCommits(at: repository.root))

        let message = "Add greeting\n\nWith a body, \"quotes\", $variables, `ticks`\nand zażółć 🎸.\n\n# not a comment"
        try repository.write("hello\n", to: "greeting.txt")
        try await git.stageAll(at: repository.root)
        let first = try await git.commit(message: message, at: repository.root)
        #expect(first == (try await repository.run("rev-parse", "HEAD")))
        #expect(try await git.lastCommitMessage(at: repository.root) == message)
        #expect(try await git.hasCommits(at: repository.root))

        try repository.write("hello again\n", to: "greeting.txt")
        try await git.stageAll(at: repository.root)
        let amended = try await git.commit(message: "Add greeting, amended", amend: true, at: repository.root)
        #expect(amended != first)
        #expect(try await repository.subjects() == ["Add greeting, amended"])
        #expect(try await repository.run("show", "HEAD:greeting.txt") == "hello again")

        try repository.write("signed\n", to: "signed.txt")
        try await git.stageAll(at: repository.root)
        try await git.commit(message: "Signed work", signoff: true, at: repository.root)
        let signed = try await git.lastCommitMessage(at: repository.root)
        #expect(signed == "Signed work\n\nSigned-off-by: Test Author <author@example.com>")
    }

    @Test func refusesEmptyCommitUnlessAllowed() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        try await repository.commit("first", files: ["a.txt": "a\n"])
        let error = await #expect(throws: GitError.self) {
            try await repository.git.commit(message: "nothing", at: repository.root)
        }
        #expect(error?.message.contains("nothing to commit") == true)
        try await repository.git.commit(message: "empty on purpose", allowEmpty: true, at: repository.root)
        #expect(try await repository.subjects() == ["first", "empty on purpose"])
    }

    @Test func commitHooksRunAndTheirRefusalIsReported() async throws {
        let repository = try await TestRepository.make()
        defer { repository.remove() }
        let hook = repository.root.appendingPathComponent(".git/hooks/commit-msg")
        try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\ngrep -q ticket \"$1\" || { echo 'no ticket in message' >&2; exit 1; }\n".utf8).write(
            to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        try repository.write("a\n", to: "a.txt")
        try await repository.git.stageAll(at: repository.root)

        let error = await #expect(throws: GitError.self) {
            try await repository.git.commit(message: "no reference", at: repository.root)
        }
        #expect(error?.message == "no ticket in message")
        try await repository.git.commit(message: "ticket 42", at: repository.root)
        #expect(try await repository.subjects() == ["ticket 42"])
    }
}

@Suite struct GitCommandLogTests {
    @Test func recordsInvocationsWithStatusAndStderr() async throws {
        let log = GitCommandLog()
        let repository = try await TestRepository.make(commandLog: log)
        defer { repository.remove() }
        log.clear()

        try await repository.git.stageAll(at: repository.root)
        _ = await repository.git.status(at: repository.root)
        await #expect(throws: GitError.self) {
            try await repository.git.switchBranch("no-such-branch", at: repository.root)
        }

        let entries = log.entries
        #expect(entries.map(\.arguments.first) == ["add", "status", "switch"])
        #expect(entries.map(\.succeeded) == [true, true, false])
        #expect(entries[2].status == 128)
        #expect(entries[2].stderr == "fatal: invalid reference: no-such-branch")
        #expect(entries.allSatisfy { $0.directory == repository.root && $0.duration > .zero })
        #expect(entries.map(\.id) == [entries[0].id, entries[0].id + 1, entries[0].id + 2])
    }

    @Test func recordsFailuresToLaunchAndTimeouts() async throws {
        let log = GitCommandLog()
        let missing = GitClient(executable: URL(fileURLWithPath: "/nonexistent/git"), environment: [:], commandLog: log)
        await #expect(throws: (any Error).self) { try await missing.version() }
        #expect(log.entries.count == 1)
        #expect(log.entries[0].status == nil && !log.entries[0].succeeded)

        let sleeper = GitClient(executable: URL(fileURLWithPath: "/bin/sleep"), environment: [:], commandLog: log)
        await #expect(throws: ProcessError.timedOut) {
            try await sleeper.execute(["5"], in: nil, timeout: .milliseconds(100))
        }
        #expect(log.entries.last?.status == nil)
        #expect(log.entries.last?.stderr == "Timed out")
    }

    @Test func keepsOnlyTheMostRecentEntries() {
        let log = GitCommandLog(capacity: 3)
        for number in 0..<10 {
            log.record(
                arguments: ["command-\(number)"], directory: nil, startedAt: Date(), duration: .zero, status: 0,
                stderr: "  padded \n")
        }
        #expect(log.entries.map(\.arguments) == [["command-7"], ["command-8"], ["command-9"]])
        #expect(log.entries.map(\.id) == [7, 8, 9])
        #expect(log.entries[0].stderr == "padded")
        log.clear()
        #expect(log.entries.isEmpty)

        let long = String(repeating: "x", count: GitCommandLog.maximumStderrLength + 100)
        log.record(arguments: [], directory: nil, startedAt: Date(), duration: .zero, status: 1, stderr: long)
        #expect(log.entries[0].stderr.count == GitCommandLog.maximumStderrLength)
    }

    @Test func logIsNotPartOfClientIdentity() {
        let executable = URL(fileURLWithPath: "/usr/bin/git")
        let plain = GitClient(executable: executable, environment: ["A": "1"])
        let logged = GitClient(executable: executable, environment: ["A": "1"], commandLog: GitCommandLog())
        #expect(plain == logged)
        #expect(plain != GitClient(executable: executable, environment: ["A": "2"]))
        #expect(plain.commandLog == nil && logged.commandLog != nil)
    }

    @Test func feedsLargeInputAndSurvivesAChildThatIgnoresIt() async throws {
        let payload = Data(repeating: UInt8(ascii: "x"), count: 2_000_000)
        let cat = GitClient(executable: URL(fileURLWithPath: "/bin/cat"), environment: [:])
        #expect(try await cat.execute([], in: nil, stdin: payload).stdout == payload)
        // `true` exits without reading; the write must fail quietly instead of raising SIGPIPE.
        let ignoring = GitClient(executable: URL(fileURLWithPath: "/usr/bin/true"), environment: [:])
        #expect(try await ignoring.execute([], in: nil, stdin: payload).succeeded)
    }
}
