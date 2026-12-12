import Foundation

/// A session Claude Code itself knows to be alive, as `claude agents --json` lists it (seen with
/// Claude Code 2.1.340). Fields this app does not know are ignored; missing ones are nil.
public struct CLISession: Decodable, Identifiable, Equatable, Sendable {
    /// What `claude attach` takes.
    public let id: String
    /// "background" for sessions started with `--bg`, "interactive" for those in a terminal.
    public let kind: String
    public let name: String?
    public let cwd: String?
    public let sessionId: String?
    /// How a background session is doing, in the CLI's words (for example "working" or "blocked").
    public let state: String?
    /// The same for an interactive session ("busy", "idle").
    public let status: String?
    /// Milliseconds since 1970.
    public let startedAt: Double?

    public var isBackground: Bool { kind == "background" }
    public var started: Date? { startedAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
    public var title: String { name.flatMap { $0.isEmpty ? nil : $0 } ?? id }

    /// The arguments that list sessions started under a folder, and that open one in a terminal.
    public static func listArguments(under folder: URL) -> [String] { ["agents", "--json", "--cwd", folder.path] }
    public static func attachArguments(for session: CLISession) -> [String] { ["attach", session.id] }

    /// Reads the CLI's answer. Entries that are not sessions are skipped; anything else unreadable is nil.
    public static func parse(_ data: Data) -> [CLISession]? {
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        return entries.compactMap { entry in
            guard let entry = entry as? [String: Any], let entry = try? JSONSerialization.data(withJSONObject: entry)
            else { return nil }
            return try? JSONDecoder().decode(CLISession.self, from: entry)
        }
    }
}
