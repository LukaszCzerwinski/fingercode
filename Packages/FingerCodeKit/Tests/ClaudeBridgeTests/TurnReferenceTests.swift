import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct TurnReferenceTests {
    @Test func aReferenceSurvivesBeingWrittenAsALink() throws {
        let plain = TurnReference(sessionID: "0a1b-2c3d", turnID: "u-17")
        #expect(plain.url.absoluteString == "fingercode://turn?session=0a1b-2c3d&turn=u-17")
        #expect(TurnReference(url: plain.url) == plain)
        // Turn ids can carry a slash (output before the first prompt); agents add a third part.
        let agent = TurnReference(sessionID: "s 1", turnID: "e1/start", agentID: "a9")
        #expect(TurnReference(url: agent.url) == agent)
        #expect(TurnReference(url: try #require(URL(string: "fingercode://turn?session=s"))) == nil)
        #expect(TurnReference(url: try #require(URL(string: "https://turn?session=s&turn=t"))) == nil)
        #expect(TurnReference(url: try #require(URL(string: "fingercode://file?session=s&turn=t"))) == nil)
    }

    @Test func referencesAreFoundInText() {
        let one = TurnReference(sessionID: "s1", turnID: "t1")
        let two = TurnReference(sessionID: "s2", turnID: "t/2", agentID: "ag")
        let text = """
            Link: \(one.url.absoluteString)
            and again (\(one.url.absoluteString)), then \(two.url.absoluteString).
            Not one: fingercode://turn?session=only
            """
        #expect(TurnReference.all(in: text) == [one, two])
        #expect(TurnReference.all(in: "nothing here").isEmpty)
    }

    @Test func aReferenceCarriesTheReplyAndSaysWhereTheRestIs() {
        let short = Turn(
            id: "t1", prompt: Prompt(text: "Why is login slow?\nDetails"),
            items: [
                .text(id: "a", markdown: "Because of the N+1 query.\n\nFix: batch it.")
            ])
        let reference = TurnReference(sessionID: "s1", turnID: "t1")
        let file = URL(fileURLWithPath: "/home/.claude/projects/-p/s1.jsonl")
        let text = ConversationMarkdown.reference(to: short, reference, sessionTitle: "Login\nperf", transcript: file)
        #expect(
            text == """
                Reference: the reply to "Why is login slow?" from session "Login perf"
                Link: fingercode://turn?session=s1&turn=t1
                Transcript: /home/.claude/projects/-p/s1.jsonl (entry t1)
                > Because of the N+1 query.
                >
                > Fix: batch it.
                """)
        #expect(TurnReference.all(in: text) == [reference])

        let long = Turn(
            id: "t2", prompt: Prompt(text: "Explain"),
            items: [
                .text(id: "a", markdown: String(repeating: "word ", count: 1_000))
            ])
        let cut = ConversationMarkdown.reference(
            to: long, TurnReference(sessionID: "s1", turnID: "t2", agentID: "x"), sessionTitle: "T", transcript: file)
        #expect(cut.contains("from agent in session \"T\""))
        #expect(cut.hasSuffix("(Cut after 2000 characters; the transcript has the rest.)"))
        #expect(cut.count < 2_400)

        let silent = ConversationMarkdown.reference(
            to: Turn(id: "t3", prompt: Prompt(text: "Do it")), reference, sessionTitle: "T", transcript: file)
        #expect(silent.contains("no written reply"))
    }

    @Test func theTranscriptIsFoundInWhateverProjectHoldsIt() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("refs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let other = home.appendingPathComponent("projects/-other")
        let agents = other.appendingPathComponent("s9/subagents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("projects/-mine"), withIntermediateDirectories: true)
        try Data().write(to: other.appendingPathComponent("s9.jsonl"))
        try Data().write(to: agents.appendingPathComponent("agent-a1.jsonl"))
        let store = TranscriptStore(claudeDirectory: home)
        #expect(
            store.transcript(for: TurnReference(sessionID: "s9", turnID: "t"))?.lastPathComponent == "s9.jsonl")
        #expect(
            store.transcript(for: TurnReference(sessionID: "s9", turnID: "t", agentID: "a1"))?.lastPathComponent
                == "agent-a1.jsonl")
        #expect(store.transcript(for: TurnReference(sessionID: "gone", turnID: "t")) == nil)
        #expect(store.transcript(for: TurnReference(sessionID: "s9", turnID: "t", agentID: "zz")) == nil)
    }
}
