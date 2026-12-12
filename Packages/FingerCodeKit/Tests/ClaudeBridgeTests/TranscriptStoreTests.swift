import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct TranscriptSummaryTests {
    @Test func theFirstTypedPromptIsTheTitleWhenThereIsNoOther() throws {
        let summary = try #require(TranscriptParser.summary(of: Fixture.early.url))
        #expect(summary.id == "session-2-1-119")
        #expect(summary.file == Fixture.early.url)
        #expect(summary.title == "Add a greeting function")
        // Prompts on every branch, the rewound one included.
        #expect(summary.promptCount == 4)
        #expect(summary.gitBranch == "main")
        #expect(summary.cliVersion == "2.1.119")
        let startedAt = try #require(summary.startedAt)
        #expect(abs(startedAt.timeIntervalSince1970 - 1_772_359_201.1) < 0.001)
        let modified = try Fixture.early.url.resourceValues(forKeys: [.contentModificationDateKey])
        #expect(summary.modifiedAt == modified.contentModificationDate)
    }

    @Test func aCustomTitleWinsAndCommandsCountAsPrompts() throws {
        let summary = try #require(TranscriptParser.summary(of: Fixture.compacted.url))
        #expect(summary.title == "Parser refactor")
        // Three typed prompts, `/compact` and `!` input; the compaction summary is not the user's.
        #expect(summary.promptCount == 5)
    }

    @Test func aGeneratedTitleWinsOverThePrompt() throws {
        let summary = try #require(TranscriptParser.summary(of: Fixture.recent.url))
        #expect(summary.title == "Fix the flaky clock test")
        // Three typed prompts, `/model`, and one queued while Claude worked; the task report is automatic.
        #expect(summary.promptCount == 5)
        #expect(summary.cliVersion == "2.1.339")
    }

    @Test func aLongFirstPromptIsCut() throws {
        let folder = try TemporaryFolder()
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "  \n" + String(repeating: "word ", count: 40) + "\nsecond line")
        let file = try folder.write(builder.data, to: "long.jsonl")
        let title = try #require(TranscriptParser.summary(of: file)?.title)
        #expect(title.count == 80)
        #expect(title.hasPrefix("word word"))
        #expect(title.hasSuffix("…"))
    }

    @Test func aSessionWithoutPromptsIsUntitledAndAMissingFileHasNoSummary() throws {
        let folder = try TemporaryFolder()
        let file = try folder.write(Data("{\"type\":\"mode\",\"mode\":\"normal\"}\n".utf8), to: "empty.jsonl")
        let summary = try #require(TranscriptParser.summary(of: file))
        #expect(summary.title == "Untitled session")
        #expect(summary.promptCount == 0)
        #expect(summary.startedAt == nil)
        #expect(TranscriptParser.summary(of: folder.url.appendingPathComponent("missing.jsonl")) == nil)
    }
}

@Suite struct TranscriptStoreTests {
    @Test func folderNamesReplaceEveryNonAlphanumericCharacter() {
        let store = TranscriptStore(claudeDirectory: URL(fileURLWithPath: "/config/claude"))
        let folder = store.folder(forProject: URL(fileURLWithPath: "/Users/me/Web Projects/Finger_Code.v2/"))
        #expect(folder.path == "/config/claude/projects/-Users-me-Web-Projects-Finger-Code-v2")
        #expect(TranscriptStore.folderName(forPath: "/a/żółw/😀") == "-a----w---")
    }

    @Test func sessionsAreTheTranscriptsDirectlyInTheFolderNewestFirst() throws {
        let home = try TemporaryFolder()
        let store = TranscriptStore(claudeDirectory: home.url)
        let project = URL(fileURLWithPath: "/work/demo")
        let folder = "projects/-work-demo"
        let old = try home.copy(
            Fixture.early.url, to: "\(folder)/11111111.jsonl", modified: Date(timeIntervalSince1970: 1000))
        let new = try home.copy(
            Fixture.recent.url, to: "\(folder)/33333333.jsonl", modified: Date(timeIntervalSince1970: 3000))
        _ = try home.copy(Fixture.early.url, to: "\(folder)/11111111.orphaned-20260301-ab.jsonl")
        _ = try home.copy(Fixture.early.url, to: "\(folder)/11111111.jsonl.superseded-20260301")
        _ = try home.copy(Fixture.early.url, to: "\(folder)/11111111/subagents/agent-a1b2c3d4.jsonl")
        _ = try home.write(Data("{}".utf8), to: "\(folder)/sessions-index.json")

        let sessions = store.sessions(forProject: project)
        #expect(sessions.map(\.id) == ["33333333", "11111111"])
        #expect(sessions.map(\.file.lastPathComponent) == [new.lastPathComponent, old.lastPathComponent])
        #expect(sessions.map(\.title) == ["Fix the flaky clock test", "Add a greeting function"])

        let conversation = try store.conversation(for: sessions[1])
        #expect(conversation.sessionID == "11111111")
        #expect(conversation.turns.count == 3)
    }

    @Test func aProjectWithoutTranscriptsHasNoSessions() throws {
        let home = try TemporaryFolder()
        let store = TranscriptStore(claudeDirectory: home.url)
        #expect(store.sessions(forProject: URL(fileURLWithPath: "/work/none")).isEmpty)
        let missing = SessionSummary(
            id: "x", file: home.url.appendingPathComponent("x.jsonl"), title: "", modifiedAt: .now)
        #expect(throws: (any Error).self) { try store.conversation(for: missing) }
    }

    @Test func aTruncatedFolderNameIsFoundByTheRecordedWorkingDirectory() throws {
        let home = try TemporaryFolder()
        let store = TranscriptStore(claudeDirectory: home.url)
        let path = "/work/" + String(repeating: "deep/", count: 50) + "demo"
        let prefix = String(TranscriptStore.folderName(forPath: path).prefix(200))
        var builder = TranscriptBuilder()
        builder.add(["type": "mode", "mode": "normal"])
        builder.add(["type": "user", "uuid": "u1", "cwd": path, "message": ["role": "user", "content": "Hi"]])
        _ = try home.write(builder.data, to: "projects/\(prefix)-1x2y3z/s.jsonl")
        var other = TranscriptBuilder()
        other.add([
            "type": "user", "uuid": "u1", "cwd": path + "/elsewhere", "message": ["role": "user", "content": "Hi"],
        ])
        _ = try home.write(other.data, to: "projects/\(prefix)-0aaaaa/s.jsonl")

        let project = URL(fileURLWithPath: path)
        #expect(store.folder(forProject: project).lastPathComponent == "\(prefix)-1x2y3z")
        #expect(store.sessions(forProject: project).map(\.id) == ["s"])
        let unknown = URL(fileURLWithPath: path + "/nowhere")
        #expect(store.folder(forProject: unknown).lastPathComponent == prefix)
    }
}

/// A folder under the system's temporary directory, removed when the value goes away.
final class TemporaryFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("transcripts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func write(_ data: Data, to path: String) throws -> URL {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }

    func copy(_ source: URL, to path: String, modified: Date? = nil) throws -> URL {
        let file = try write(Data(contentsOf: source), to: path)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
        }
        return file
    }
}

@Suite struct TranscriptStoreSymlinkTests {
    /// `/tmp` is a symlink to `/private/tmp`; Claude Code names the folder after the resolved path.
    @Test func theProjectPathIsResolvedTheWayTheCLISeesIt() throws {
        let name = "fb-store-\(UUID().uuidString.prefix(8))"
        let project = URL(fileURLWithPath: "/tmp/\(name)", isDirectory: true)
        let claude = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: project)
            try? FileManager.default.removeItem(at: claude)
        }
        let expected = claude.appendingPathComponent("projects/-private-tmp-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: expected, withIntermediateDirectories: true)
        let store = TranscriptStore(claudeDirectory: claude)
        #expect(store.folder(forProject: project).path == expected.path)
        #expect(
            store.folder(forProject: URL(fileURLWithPath: "/private/tmp/\(name)", isDirectory: true)).path
                == expected.path)
    }
}

@Suite struct TranscriptLookupTests {
    /// A Claude Code folder with one conversation in the project's folder and one in another's.
    private func makeStore() throws -> (TranscriptStore, URL) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projects = home.appendingPathComponent("projects")
        for (folder, name) in [("-work-app", "here"), ("-work-app-wt-fix", "elsewhere")] {
            let directory = projects.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("{}\n".utf8).write(to: directory.appendingPathComponent(name + ".jsonl"))
        }
        return (TranscriptStore(claudeDirectory: home), home)
    }

    @Test func findsAConversationInTheFolderItWasStartedInAndInAnyOther() throws {
        let (store, home) = try makeStore()
        defer { try? FileManager.default.removeItem(at: home) }
        let project = URL(fileURLWithPath: "/work/app")
        #expect(store.transcript(ofSession: "here", startedIn: project)?.lastPathComponent == "here.jsonl")
        let other = try #require(store.transcript(ofSession: "elsewhere", startedIn: project))
        #expect(other.deletingLastPathComponent().lastPathComponent == "-work-app-wt-fix")
        #expect(store.transcript(ofSession: "gone", startedIn: project) == nil)
    }

    @Test func whereItWasLastSeenIsTrustedOnlyWhileTheFileIsThere() throws {
        let (store, home) = try makeStore()
        defer { try? FileManager.default.removeItem(at: home) }
        let seen = home.appendingPathComponent("projects/-work-app/here.jsonl").path
        #expect(store.transcript(ofSession: "here", lastSeenAt: seen)?.path == seen)
        // A path that names another conversation, or nothing, is not taken for this one.
        #expect(store.transcript(ofSession: "elsewhere", lastSeenAt: seen)?.lastPathComponent == "elsewhere.jsonl")
        #expect(store.transcript(ofSession: "gone", lastSeenAt: "/nowhere/gone.jsonl") == nil)
    }

    @Test func anIdThatIsNotAFileNameFindsNothing() throws {
        let (store, home) = try makeStore()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(store.transcript(ofSession: "../-work-app/here") == nil)
        #expect(store.transcript(ofSession: "") == nil)
    }
}
