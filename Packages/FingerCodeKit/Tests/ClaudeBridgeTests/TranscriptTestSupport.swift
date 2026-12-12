import Foundation

@testable import ClaudeBridge

/// The synthetic transcripts under `Fixtures/`, written by hand from the shapes recorded in
/// `docs/research/claude-code-integration.md`, section 5. They contain no real conversation.
enum Fixture: String {
    /// 2.1.119 style: no titles, no `last-prompt`, a rewound (dead) branch, Edit and Write.
    case early = "session-2-1-119"
    /// 2.1.281 style: compaction, parallel calls, an agent, a denied tool, `!` input, interruptions.
    case compacted = "session-2-1-281"
    /// 2.1.339 style: request plumbing, `turn_duration`, `local_command`, an API error, unknown shapes,
    /// a malformed line and a last line cut short.
    case recent = "session-2-1-339"

    var url: URL {
        guard let resources = Bundle.module.resourceURL else { fatalError("The test bundle has no resources") }
        return resources.appendingPathComponent("Fixtures/\(rawValue).jsonl")
    }

    func conversation() throws -> Conversation {
        TranscriptParser.conversation(from: try Data(contentsOf: url), sessionID: rawValue)
    }
}

extension Turn {
    var tools: [ToolCall] {
        items.compactMap { item -> ToolCall? in
            if case .tool(let call) = item { return call }
            return nil
        }
    }

    var markers: [Marker.Kind] {
        items.compactMap { item -> Marker.Kind? in
            if case .marker(let marker) = item { return marker.kind }
            return nil
        }
    }

    var texts: [String] {
        items.compactMap { item -> String? in
            if case .text(_, let markdown) = item { return markdown }
            return nil
        }
    }
}

/// Builds small transcripts for tests that need one particular shape.
struct TranscriptBuilder {
    private(set) var lines: [String] = []

    var data: Data { Data((lines.joined(separator: "\n") + "\n").utf8) }

    mutating func add(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        lines.append(String(decoding: data, as: UTF8.self))
    }

    mutating func addRaw(_ line: String) {
        lines.append(line)
    }

    mutating func user(_ uuid: String, parent: String?, _ content: Any, extra: [String: Any] = [:]) {
        add(
            envelope("user", uuid, parent).merging(["message": ["role": "user", "content": content]]) { $1 }
                .merging(extra) { $1 })
    }

    mutating func assistant(
        _ uuid: String, parent: String?, message: String, block: [String: Any], model: String = "claude-opus-4-1"
    ) {
        let body: [String: Any] = ["id": message, "role": "assistant", "model": model, "content": [block]]
        add(envelope("assistant", uuid, parent).merging(["message": body]) { $1 })
    }

    mutating func system(_ uuid: String, parent: String?, subtype: String, extra: [String: Any] = [:]) {
        add(envelope("system", uuid, parent).merging(["subtype": subtype]) { $1 }.merging(extra) { $1 })
    }

    private func envelope(_ type: String, _ uuid: String, _ parent: String?) -> [String: Any] {
        [
            "type": type, "uuid": uuid, "parentUuid": parent ?? NSNull(), "sessionId": "s", "version": "2.1.339",
            "timestamp": "2026-03-01T10:00:00.000Z", "cwd": "/work/demo", "gitBranch": "main", "isSidechain": false,
        ]
    }

    static func text(_ text: String) -> [String: Any] { ["type": "text", "text": text] }
}
