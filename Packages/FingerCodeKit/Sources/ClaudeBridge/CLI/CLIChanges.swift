import Foundation

/// What became different between two readings of the installed Claude Code: what a new version added
/// and took away, in the terms this app works with.
public struct CLIChanges: Sendable, Equatable, Codable {
    public struct Difference: Sendable, Equatable, Codable {
        public var added: [String] = []
        public var removed: [String] = []
        public var isEmpty: Bool { added.isEmpty && removed.isEmpty }

        init(from old: [String], to new: [String]) {
            let before = Set(old)
            let after = Set(new)
            added = new.filter { !before.contains($0) }
            removed = old.filter { !after.contains($0) }
        }
    }

    public var from: CLIVersion?
    public var to: CLIVersion?
    /// By display name ("Opus 5.5"), so an alias that now stands for a newer model shows as a new model.
    public var models: Difference
    public var effortLevels: Difference
    public var permissionModes: Difference
    public var commands: Difference
    public var options: Difference
    public var subcommands: Difference
    public var hookEvents: Difference

    public var isEmpty: Bool {
        [models, effortLevels, permissionModes, commands, options, subcommands, hookEvents].allSatisfy(\.isEmpty)
    }

    /// A list is compared only when both readings have it: a reading that failed is not a removal.
    public init(from old: CLICapabilities, to new: CLICapabilities) {
        func difference(_ before: [String], _ after: [String]) -> Difference {
            before.isEmpty || after.isEmpty ? Difference(from: [], to: []) : Difference(from: before, to: after)
        }
        from = old.version
        to = new.version
        models = difference(old.models.map(\.displayName), new.models.map(\.displayName))
        effortLevels = difference(old.effortLevels, new.effortLevels)
        permissionModes = difference(old.permissionModes, new.permissionModes)
        commands = difference(old.commands.map(\.name), new.commands.map(\.name))
        let trusted = old.help?.isTrustworthy == true && new.help?.isTrustworthy == true
        options =
            trusted
            ? difference(Self.primaryOptions(old.help), Self.primaryOptions(new.help)) : Difference(from: [], to: [])
        subcommands =
            trusted
            ? difference(old.help?.commands.compactMap(\.first) ?? [], new.help?.commands.compactMap(\.first) ?? [])
            : Difference(from: [], to: [])
        hookEvents = difference(old.hookEvents ?? [], new.hookEvents ?? [])
    }

    /// One spelling per option: the last, which is the dashed one where there are two.
    private static func primaryOptions(_ help: CLIHelp?) -> [String] { help?.options.compactMap(\.names.last) ?? [] }
}

/// Something about the installed Claude Code that this app cannot work with as it is, said so that the
/// user knows what to expect instead of finding a session that will not start.
public struct CLICompatibilityIssue: Sendable, Equatable, Codable, Identifiable {
    public enum Severity: String, Sendable, Codable { case limited, broken }

    public var id: String
    public var severity: Severity
    public var title: String
    public var detail: String
}

public enum CLICompatibility {
    /// What this app passes to every session, and cannot do without.
    static let requiredOptions = ["--session-id", "--resume"]
    /// What it passes when asked to, with what is lost when the CLI no longer takes it.
    static let optionalOptions: [(name: String, loss: String)] = [
        ("--model", "The model of a session cannot be chosen here."),
        ("--effort", "The effort of a session cannot be chosen here."),
        ("--permission-mode", "The permission mode of a session cannot be chosen here."),
        ("--name", "Session names are not passed on to Claude Code."),
        ("--add-dir", "Linked folders are not opened to a session."),
        ("--fork-session", "A session cannot be forked."),
        ("--plugin-dir", "Sessions run without live status and without question cards."),
        ("--settings", "Context and limit readings are not available."),
        ("--disallowedTools", "MCP servers cannot be switched off per project."),
        ("--chrome", "Claude in Chrome cannot be switched per project."),
    ]
    /// Options a prompt may directly follow on the command line; one that began to take several values
    /// would take the prompt for one of them.
    static let singleValueOptions = [
        "--session-id", "--resume", "--model", "--permission-mode", "--effort", "--name", "--plugin-dir", "--settings",
    ]

    public static func issues(for capabilities: CLICapabilities) -> [CLICompatibilityIssue] {
        var issues: [CLICompatibilityIssue] = []
        if let version = capabilities.version, version < .minimum {
            issues.append(
                CLICompatibilityIssue(
                    id: "minimum-version", severity: .limited,
                    title: "Claude Code \(version) is older than \(CLIVersion.minimum)",
                    detail: "Sessions run as a plain terminal: live status, question cards and the editor "
                        + "connection need \(CLIVersion.minimum) or later. Update Claude Code to get them."))
        }
        guard let help = capabilities.help, help.isTrustworthy else { return issues }
        for name in requiredOptions where !help.has(name) {
            issues.append(
                CLICompatibilityIssue(
                    id: "missing\(name)", severity: .broken, title: "Claude Code no longer lists \(name)",
                    detail: "Sessions are started with it. They may not start until FingerCode is updated."))
        }
        for (name, loss) in optionalOptions where !help.has(name) {
            issues.append(
                CLICompatibilityIssue(
                    id: "missing\(name)", severity: .limited, title: "Claude Code no longer lists \(name)",
                    detail: loss + " The option is left out so that sessions still start."))
        }
        for name in singleValueOptions where help.option(name)?.isVariadic == true {
            issues.append(
                CLICompatibilityIssue(
                    id: "variadic\(name)", severity: .limited, title: "\(name) now takes several values",
                    detail: "A first prompt given with a new session could be read as one of them."))
        }
        return issues
    }
}
