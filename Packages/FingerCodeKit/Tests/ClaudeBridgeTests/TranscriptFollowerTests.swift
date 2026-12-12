import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct TranscriptFollowerTests {
    private static func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("follow-\(UUID().uuidString).jsonl")
    }

    private static func append(_ text: String, to file: URL) throws {
        if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    @Test func eachReadDecodesOnlyWhatWasAppendedAndMatchesAFullRead() async throws {
        let file = Self.temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "First")
        builder.assistant("a1", parent: "u1", message: "m1", block: TranscriptBuilder.text("One"))
        try builder.data.write(to: file)
        let follower = TranscriptFollower(file: file, sessionID: "s")
        #expect(try await follower.read().turns.map(\.id) == ["u1"])
        let firstSize = builder.data.count
        #expect(await follower.lastDecodedByteCount == firstSize)

        var more = TranscriptBuilder()
        more.user("u2", parent: "a1", "Second")
        more.assistant("a2", parent: "u2", message: "m2", block: TranscriptBuilder.text("Two"))
        try Self.append(String(decoding: more.data, as: UTF8.self), to: file)
        let conversation = try await follower.read()
        #expect(await follower.lastDecodedByteCount == more.data.count)
        #expect(conversation == TranscriptParser.conversation(from: try Data(contentsOf: file), sessionID: "s"))
        #expect(conversation.turns.map(\.texts) == [["One"], ["Two"]])

        // Nothing new: nothing decoded, same conversation.
        #expect(try await follower.read() == conversation)
        #expect(await follower.lastDecodedByteCount == 0)
    }

    @Test func aLineStillBeingWrittenIsNotCountedTwiceOnceItIsFinished() async throws {
        let file = Self.temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "First")
        builder.assistant("a1", parent: "u1", message: "m1", block: TranscriptBuilder.text("One"))
        let lines = builder.lines
        // The second line arrives in two pieces, then whole but without its newline, then with it.
        try Self.append(lines[0] + "\n" + lines[1].prefix(20), to: file)
        let follower = TranscriptFollower(file: file, sessionID: "s")
        #expect(try await follower.read().turns.map(\.texts) == [[]])
        try Self.append(String(lines[1].dropFirst(20)), to: file)
        #expect(try await follower.read().turns.map(\.texts) == [["One"]])
        try Self.append("\n", to: file)
        let finished = try await follower.read()
        #expect(finished.turns.map(\.texts) == [["One"]])
        #expect(finished.unrecognisedEntryCount == 0)
        #expect(finished == TranscriptParser.conversation(from: try Data(contentsOf: file), sessionID: "s"))
    }

    @Test func aReplacedOrShortenedFileIsReadFromTheStart() async throws {
        let file = Self.temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "First prompt, long enough to be longer than the next file")
        try builder.data.write(to: file)
        let follower = TranscriptFollower(file: file, sessionID: "s")
        #expect(try await follower.read().turns.map(\.id) == ["u1"])

        var other = TranscriptBuilder()
        other.user("x1", parent: nil, "Other")
        try FileManager.default.removeItem(at: file)
        try other.data.write(to: file)
        #expect(try await follower.read().turns.map(\.id) == ["x1"])

        // Same file, cut short in place.
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 0)
        try handle.close()
        #expect(try await follower.read().turns.isEmpty)
    }

    @Test func theFinalReplyIsWhatWasWrittenAfterTheLastToolCall() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "Do it")
        builder.assistant("a1", parent: "u1", message: "m1", block: TranscriptBuilder.text("Looking."))
        let tool: [String: Any] = ["type": "tool_use", "id": "t1", "name": "Bash", "input": ["command": "ls"]]
        builder.assistant("a2", parent: "a1", message: "m2", block: tool)
        var conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.turns.last?.finalReply == nil)
        builder.assistant("a3", parent: "a2", message: "m3", block: TranscriptBuilder.text("Done."))
        builder.assistant("a4", parent: "a3", message: "m4", block: TranscriptBuilder.text("Both pass."))
        conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.turns.last?.finalReply == "Done.\n\nBoth pass.")
    }
}
