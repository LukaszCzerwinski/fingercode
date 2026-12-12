import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct SessionIndexTests {
    private let project = URL(fileURLWithPath: "/work/demo")

    private func transcript(_ prompt: String, reply: String) -> Data {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, prompt)
        builder.assistant("a1", parent: "u1", message: "m1", block: TranscriptBuilder.text(reply))
        return builder.data
    }

    private func write(_ data: Data, session: String, in home: TemporaryFolder) throws -> URL {
        try home.write(data, to: "projects/\(TranscriptStore.folderName(forPath: project.path))/\(session).jsonl")
    }

    @Test func findsTurnsAcrossSessionsAndMarksTheMatch() async throws {
        let home = try TemporaryFolder()
        let store = TranscriptStore(claudeDirectory: home.url)
        _ = try write(
            transcript("Rename the parser", reply: "Done, the tokenizer is untouched."), session: "one", in: home)
        _ = try write(transcript("Run the tests", reply: "The Parser tests are green."), session: "two", in: home)
        let index = try SessionIndex(file: home.url.appendingPathComponent("index/sessions.sqlite"))
        #expect(try await index.update(project: project, store: store) == 2)

        let hits = try await index.search("parser", project: project, store: store)
        #expect(Set(hits.map(\.sessionID)) == ["one", "two"])
        #expect(hits.allSatisfy { $0.snippet.contains(SessionIndex.matchStart) })
        #expect(hits.first { $0.sessionID == "one" }?.sessionTitle == "Rename the parser")

        // Every word is required; the last one matches as a prefix.
        #expect(try await index.search("parser gre", project: project, store: store).map(\.sessionID) == ["two"])
        #expect(try await index.search("parser missing", project: project, store: store).isEmpty)
        #expect(try await index.search("  ", project: project, store: store).isEmpty)
    }

    @Test func rereadsOnlyWhatChangedAndForgetsDeletedTranscripts() async throws {
        let home = try TemporaryFolder()
        let store = TranscriptStore(claudeDirectory: home.url)
        let one = try write(transcript("Alpha", reply: "first"), session: "one", in: home)
        let two = try write(transcript("Beta", reply: "second"), session: "two", in: home)
        let file = home.url.appendingPathComponent("sessions.sqlite")
        let index = try SessionIndex(file: file)
        #expect(try await index.update(project: project, store: store) == 2)
        #expect(try await index.update(project: project, store: store) == 0)

        try transcript("Alpha", reply: "first, then gamma arrived").write(to: one)
        try FileManager.default.removeItem(at: two)
        #expect(try await index.update(project: project, store: store) == 1)
        #expect(try await index.search("gamma", project: project, store: store).map(\.sessionID) == ["one"])
        #expect(try await index.search("beta", project: project, store: store).isEmpty)
        // The old text of a re-read transcript is gone, not doubled.
        #expect(try await index.search("alpha", project: project, store: store).count == 1)

        // A second index on the same file sees the same data.
        let reopened = try SessionIndex(file: file)
        #expect(try await reopened.search("gamma", project: project, store: store).count == 1)
    }

    @Test func otherProjectsAreNotSearched() async throws {
        let home = try TemporaryFolder()
        let store = TranscriptStore(claudeDirectory: home.url)
        _ = try write(transcript("Alpha", reply: "first"), session: "one", in: home)
        let index = try SessionIndex(file: home.url.appendingPathComponent("sessions.sqlite"))
        try await index.update(project: project, store: store)
        let other = URL(fileURLWithPath: "/work/other")
        #expect(try await index.search("alpha", project: other, store: store).isEmpty)
    }

    @Test func whatIsTypedIsTakenLiterally() {
        #expect(SessionIndex.matchExpression(for: "foo-bar OR \"x\"") == "\"foo\" \"bar\" \"OR\" \"x\"*")
        #expect(SessionIndex.matchExpression(for: " *:() ") == nil)
    }
}

@Suite struct SubagentTranscriptTests {
    @Test func aSubagentTranscriptSitsBesideItsSessionAndReadsAsAConversation() throws {
        let home = try TemporaryFolder()
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "Find the tests", extra: ["isSidechain": true, "agentId": "abc"])
        builder.assistant("a1", parent: "u1", message: "m1", block: TranscriptBuilder.text("None yet."))
        let session = home.url.appendingPathComponent("projects/p/1234.jsonl")
        let file = TranscriptStore.subagentTranscript(ofSession: session, agentID: "abc")
        #expect(file.path.hasSuffix("projects/p/1234/subagents/agent-abc.jsonl"))
        let written = try home.write(builder.data, to: "projects/p/1234/subagents/agent-abc.jsonl")
        let conversation = TranscriptParser.conversation(from: try Data(contentsOf: written), sessionID: "1234/abc")
        #expect(conversation.turns.count == 1)
        #expect(conversation.turns[0].prompt.text == "Find the tests")
        #expect(conversation.turns[0].texts == ["None yet."])
    }
}
