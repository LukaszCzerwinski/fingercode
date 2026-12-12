import Foundation

/// Points at one turn of one conversation: a session's, or a subagent's inside a session.
///
/// Written as a `fingercode://turn?…` link, a reference survives being pasted into a prompt, a note or
/// another session, and FingerCode can open it again as long as Claude Code keeps the transcript.
public struct TurnReference: Sendable, Hashable {
    public var sessionID: String
    public var turnID: String
    /// Set when the turn belongs to a subagent's conversation.
    public var agentID: String?

    public init(sessionID: String, turnID: String, agentID: String? = nil) {
        self.sessionID = sessionID
        self.turnID = turnID
        self.agentID = agentID
    }

    public static let scheme = "fingercode"
    private static let host = "turn"

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        components.queryItems = [
            URLQueryItem(name: "session", value: sessionID), URLQueryItem(name: "turn", value: turnID),
        ]
        if let agentID { components.queryItems?.append(URLQueryItem(name: "agent", value: agentID)) }
        // The three parts are identifiers, so the components always form a URL.
        return components.url ?? URL(fileURLWithPath: "/")
    }

    public init?(url: URL) {
        guard url.scheme == Self.scheme, url.host() == Self.host,
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let session = value("session"), let turn = value("turn") else { return nil }
        self.init(sessionID: session, turnID: turn, agentID: value("agent"))
    }

    /// Every reference written in `text`, in order, each once.
    public static func all(in text: String) -> [TurnReference] {
        guard text.contains(scheme + "://") else { return [] }
        var found: [TurnReference] = []
        for match in text.matches(of: /fingercode:\/\/turn\?[A-Za-z0-9%&=._~\-\/]+/) {
            // A full stop right after a link ends the sentence, not the link.
            let link = String(match.output).trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard let url = URL(string: link), let reference = TurnReference(url: url),
                !found.contains(reference)
            else { continue }
            found.append(reference)
        }
        return found
    }
}

extension TranscriptStore {
    /// The transcript a reference points into, looked for in every project folder: a reference can name a
    /// session of another project. Nil once Claude Code has deleted it.
    public func transcript(for reference: TurnReference) -> URL? {
        let projects = claudeDirectory.appendingPathComponent("projects", isDirectory: true)
        let folders =
            (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            let session = folder.appendingPathComponent(reference.sessionID + ".jsonl")
            let file = reference.agentID.map { Self.subagentTranscript(ofSession: session, agentID: $0) } ?? session
            if FileManager.default.fileExists(atPath: file.path) { return file }
        }
        return nil
    }
}

extension ConversationMarkdown {
    /// How much of a reply a reference carries along. The rest stays one `Read` away, in the transcript.
    public static let referenceQuoteLimit = 2_000

    /// A turn of one conversation, written for the prompt of another: where it is from, a link FingerCode
    /// can open, the transcript Claude can read for the whole exchange, and the reply itself, cut when long.
    public static func reference(
        to turn: Turn, _ reference: TurnReference, sessionTitle: String, transcript: URL
    ) -> String {
        let source = reference.agentID == nil ? "session" : "agent in session"
        let title = sessionTitle.replacingOccurrences(of: "\n", with: " ")
        var lines = [
            "Reference: the reply to \"\(String(turn.prompt.headline.prefix(120)))\" from \(source) \"\(title)\""
        ]
        lines.append("Link: \(reference.url.absoluteString)")
        lines.append("Transcript: \(transcript.path) (entry \(turn.id))")
        let reply = reply(of: turn)
        if reply.isEmpty {
            lines.append("(That turn has no written reply; see the transcript for what was done.)")
        } else if reply.count > referenceQuoteLimit {
            lines.append(quoted(String(reply.prefix(referenceQuoteLimit))))
            lines.append("(Cut after \(referenceQuoteLimit) characters; the transcript has the rest.)")
        } else {
            lines.append(quoted(reply))
        }
        return lines.joined(separator: "\n")
    }
}
