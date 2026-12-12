import Foundation

/// What `claude --help` says the installed Claude Code accepts: its options, the values an option is
/// limited to, and its commands. Read from the text the CLI prints, so a new version's flags and choices
/// are known without this app being told about them.
///
/// The help is not the whole truth (some options are hidden from it), so it is used to learn what was
/// added and what a listed option accepts, and never as proof that an unlisted option is gone unless the
/// text was clearly understood (`isTrustworthy`).
public struct CLIHelp: Sendable, Equatable, Codable {
    public struct Option: Sendable, Equatable, Codable {
        /// Every long spelling, with its dashes: `["--disallowedTools", "--disallowed-tools"]`.
        public var names: [String]
        /// Whether the option takes a value at all.
        public var takesValue: Bool
        /// Whether it takes several values (`<tools...>`), and so swallows what follows it.
        public var isVariadic: Bool
        /// The values it is limited to, in the order the help gives them; empty when it says none.
        public var choices: [String]
        public var summary: String
    }

    public var options: [Option]
    /// The command names, each with its aliases: `[["update", "upgrade"], ["mcp"]]`.
    public var commands: [[String]]

    public init(options: [Option] = [], commands: [[String]] = []) {
        self.options = options
        self.commands = commands
    }

    public func option(_ name: String) -> Option? { options.first { $0.names.contains(name) } }
    public func has(_ name: String) -> Bool { option(name) != nil }
    public func hasCommand(_ name: String) -> Bool { commands.contains { $0.contains(name) } }
    public var optionNames: Set<String> { Set(options.flatMap(\.names)) }

    /// Whether the text was understood well enough to conclude that an option it does not list is not
    /// there: it must have the options every Claude Code has had for years.
    public var isTrustworthy: Bool {
        options.count >= 10 && ["--resume", "--model", "--print", "--version"].allSatisfy(has)
    }

    // MARK: Parsing

    /// Reads commander-style help: an `Options:` and a `Commands:` section, entries indented by two
    /// spaces, descriptions beside the entry or on the lines under it.
    public static func parse(_ text: String) -> CLIHelp {
        enum Section { case none, options, commands }
        var section = Section.none
        var options: [(head: String, body: [String])] = []
        var commands: [[String]] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !line.hasPrefix(" "), trimmed.hasSuffix(":") {
                switch trimmed.lowercased() {
                case "options:": section = .options
                case "commands:": section = .commands
                default: section = .none
                }
                continue
            }
            let indent = line.prefix { $0 == " " }.count
            switch section {
            case .options:
                if indent == 2, trimmed.hasPrefix("-") {
                    options.append((trimmed, []))
                } else if !options.isEmpty, !trimmed.isEmpty {
                    options[options.count - 1].body.append(trimmed)
                }
            case .commands:
                guard indent == 2, let first = trimmed.split(separator: " ").first else { continue }
                let names = first.split(separator: "|").map(String.init)
                if names.allSatisfy({ $0.wholeMatch(of: /[a-z][a-z0-9-]*/) != nil }) { commands.append(names) }
            case .none:
                continue
            }
        }
        return CLIHelp(options: options.compactMap { option(head: $0.head, body: $0.body) }, commands: commands)
    }

    /// One entry: `-r, --resume [value]   Resume a conversation…` and the lines that continue it.
    private static func option(head: String, body: [String]) -> Option? {
        // The spellings and the value come before the first run of two spaces; the description after it.
        let signature: Substring
        var description: [String] = []
        if let gap = head.firstRange(of: /\s{2,}/) {
            signature = head[..<gap.lowerBound]
            description.append(String(head[gap.upperBound...]))
        } else {
            signature = head[...]
        }
        description += body
        let names = signature.matches(of: /--[A-Za-z0-9][A-Za-z0-9-]*/).map { String($0.0) }
        guard !names.isEmpty else { return nil }
        let value = signature.firstMatch(of: /[<\[][^>\]]*[>\]]/).map { String($0.0) }
        let summary = description.joined(separator: " ")
        return Option(
            names: names, takesValue: value != nil, isVariadic: value?.contains("...") ?? false,
            choices: choices(in: summary), summary: summary)
    }

    /// The values a description limits an option to: `(choices: "a", "b")`, or a plain list in brackets
    /// such as `(low, medium, high, xhigh, max)`.
    static func choices(in summary: String) -> [String] {
        if let listed = summary.firstMatch(of: /\(choices: ([^)]*)\)/) {
            return listed.1.matches(of: /"([^"]+)"/).map { String($0.1) }
        }
        // The last such list of the description, of single words only: prose in brackets has spaces.
        let lists = summary.matches(of: /\(([A-Za-z][A-Za-z0-9_-]*(?:, [A-Za-z][A-Za-z0-9_-]*)+)\)/)
        guard let last = lists.last else { return [] }
        return last.1.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
