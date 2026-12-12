import Foundation

/// A `/command` that can be typed as a prompt in a Claude Code session.
public struct SlashCommand: Sendable, Equatable, Identifiable {
    public enum Source: String, Sendable { case project, user, builtIn }

    /// Without the slash.
    public var name: String
    public var detail: String
    public var source: Source
    public var id: String { name }
}

/// The commands offered while a prompt starts with `/`: the project's and the user's own commands and
/// skills, read from their Markdown files, and Claude Code's common built-in ones.
public enum SlashCommands {
    /// Claude Code's own commands that are left out on purpose: typed into a session, `/model` and
    /// `/effort` change the user's saved defaults, and the session's own controls set both for that
    /// session only.
    public static let withheld: Set<String> = ["model", "effort"]

    /// Claude Code's commands that work only at its own prompt, which is why the CLI does not list them
    /// when asked for its commands, and the common ones for when it cannot be asked at all.
    public static let builtIn: [SlashCommand] = [
        ("clear", "Start over with an empty context"),
        ("compact", "Summarise the conversation to free context"),
        ("context", "Show what the context window holds"),
        ("cost", "Show what this session has used"),
        ("help", "List Claude Code's commands"),
        ("init", "Write a CLAUDE.md for this project"),
        ("memory", "Edit the memory files"),
        ("review", "Review the current changes"),
        ("rewind", "Go back to an earlier point of the conversation"),
        ("agents", "Manage subagents"),
        ("mcp", "Manage MCP servers"),
        ("permissions", "See and change what tools may do"),
        ("status", "Show version, account and connection"),
    ].map { SlashCommand(name: $0.0, detail: $0.1, source: .builtIn) }

    /// Everything on offer for a project, its own first. A name defined twice keeps its first definition.
    /// `listed`: the commands the installed Claude Code says it has (name and what it does), which come
    /// before the ones kept here, so a command a new version adds is offered without this app knowing it.
    public static func all(
        projectRoot: URL, claudeDirectory: URL, listed: [(name: String, detail: String)] = []
    ) -> [SlashCommand] {
        let project = projectRoot.appendingPathComponent(".claude", isDirectory: true)
        var seen = Set<String>()
        let found =
            defined(in: project, source: .project) + defined(in: claudeDirectory, source: .user)
            + ownCommands(listed: listed)
        return found.filter { seen.insert($0.name).inserted }
    }

    /// Claude Code's own commands: the well-known ones first, in the order kept here and in the CLI's
    /// words where it has some, then the rest of what it lists. Names it marks as internal are skipped.
    public static func ownCommands(listed: [(name: String, detail: String)]) -> [SlashCommand] {
        let offered = listed.filter { !withheld.contains($0.name) && !$0.name.hasPrefix("_") }
        let details = Dictionary(offered.map { ($0.name, $0.detail) }, uniquingKeysWith: { first, _ in first })
        let common = builtIn.map { command in
            SlashCommand(
                name: command.name, detail: details[command.name].flatMap { $0.isEmpty ? nil : $0 } ?? command.detail,
                source: .builtIn)
        }
        let known = Set(builtIn.map(\.name))
        let rest = offered.filter { !known.contains($0.name) }
            .map { SlashCommand(name: $0.name, detail: $0.detail.isEmpty ? "Command" : $0.detail, source: .builtIn) }
        return common + rest
    }

    /// The commands that continue what is typed after the slash: those starting with it, then those
    /// containing it.
    public static func matching(_ query: String, in commands: [SlashCommand], limit: Int = 8) -> [SlashCommand] {
        let typed = query.lowercased()
        guard !typed.isEmpty else { return Array(commands.prefix(limit)) }
        let starting = commands.filter { $0.name.lowercased().hasPrefix(typed) }
        let containing = commands.filter {
            let name = $0.name.lowercased()
            return !name.hasPrefix(typed) && name.contains(typed)
        }
        return Array((starting + containing).prefix(limit))
    }

    /// `commands/*.md` (a folder becomes a `folder:name` prefix) and `skills/<name>/SKILL.md`.
    static func defined(in folder: URL, source: SlashCommand.Source) -> [SlashCommand] {
        let manager = FileManager.default
        var commands: [SlashCommand] = []
        // Resolved, so that the files found below start with exactly this path.
        let commandsFolder = folder.appendingPathComponent("commands", isDirectory: true).resolvingSymlinksInPath()
        let files =
            manager.enumerator(at: commandsFolder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []
        for file in files where file.pathExtension == "md" {
            let path = file.resolvingSymlinksInPath().deletingPathExtension().path
            guard path.hasPrefix(commandsFolder.path + "/") else { continue }
            let relative = path.dropFirst(commandsFolder.path.count + 1)
            let name = relative.split(separator: "/").joined(separator: ":")
            commands.append(SlashCommand(name: name, detail: description(of: file) ?? "Command", source: source))
        }
        let skillsFolder = folder.appendingPathComponent("skills", isDirectory: true)
        for skill in (try? manager.contentsOfDirectory(at: skillsFolder, includingPropertiesForKeys: nil)) ?? [] {
            let file = skill.appendingPathComponent("SKILL.md")
            guard manager.fileExists(atPath: file.path) else { continue }
            commands.append(
                SlashCommand(name: skill.lastPathComponent, detail: description(of: file) ?? "Skill", source: source))
        }
        return commands.sorted { $0.name < $1.name }
    }

    /// The `description:` of the file's front matter, or its first line of text.
    static func description(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
        let lines = head.split(separator: "\n", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        var body = lines[...]
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            for line in lines[1..<end] where line.hasPrefix("description:") {
                let value = line.dropFirst("description:".count).trimmingCharacters(in: .whitespaces)
                let unquoted = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !unquoted.isEmpty { return String(unquoted.prefix(120)) }
            }
            body = lines[(end + 1)...]
        }
        let first = body.first { !$0.isEmpty }?.drop { $0 == "#" || $0 == " " }
        return first.flatMap { $0.isEmpty ? nil : String($0.prefix(120)) }
    }
}
