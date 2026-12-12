import FingerCodeCore
import Foundation

/// What the installed Claude Code can do, as found by asking it: nothing here is a list kept by hand.
/// Found again whenever the executable changes, so an update of Claude Code is taken in without an
/// update of this app.
public struct CLICapabilities: Sendable, Equatable, Codable {
    public var version: CLIVersion?
    /// The executable these were read from, with links resolved.
    public var executable: String
    public var probedAt: Date
    /// Nil when `--help` could not be read.
    public var help: CLIHelp?
    /// Empty when the CLI did not answer the question (see `CLIHandshake`).
    public var models: [CLIModel]
    public var commands: [CLICommand]
    /// Which of the bridge's hook events this CLI knows; nil when it could not be asked.
    public var hookEvents: [String]?

    public init(
        version: CLIVersion? = nil, executable: String = "", probedAt: Date = .now, help: CLIHelp? = nil,
        models: [CLIModel] = [], commands: [CLICommand] = [], hookEvents: [String]? = nil
    ) {
        self.version = version
        self.executable = executable
        self.probedAt = probedAt
        self.help = help
        self.models = models
        self.commands = commands
        self.hookEvents = hookEvents
    }

    /// The values `--effort` takes, lowest first. From the help; else whatever the models say they take.
    public var effortLevels: [String] {
        if let listed = help?.option("--effort")?.choices, !listed.isEmpty { return listed }
        var seen = Set<String>()
        return models.flatMap(\.effortLevels).filter { seen.insert($0).inserted }
    }

    /// The values `--permission-mode` takes, in the help's order.
    public var permissionModes: [String] { help?.option("--permission-mode")?.choices ?? [] }

    /// The effort levels one model takes, when the CLI said so for that model.
    public func effortLevels(forModel name: String?) -> [String]? {
        guard let name, !name.isEmpty else { return models.first(where: \.isDefault)?.effortLevels.nonEmpty }
        let model = models.first { $0.value == name || $0.resolvedModel == name || $0.displayName == name }
        return model?.effortLevels.nonEmpty
    }

    /// Whether an option may be passed. Unknown (no readable help) counts as yes: the flags this app
    /// uses have been in Claude Code since its minimum version.
    public func accepts(_ option: String) -> Bool {
        guard let help, help.isTrustworthy else { return true }
        return help.has(option)
    }
}

extension Array {
    fileprivate var nonEmpty: [Element]? { isEmpty ? nil : self }
}

/// Finds out what an installed Claude Code can do. Three questions, asked side by side, none of which
/// reaches a model: its help text, its models and commands, and which hook events it knows.
public enum CLIProbe {
    /// A cheap fingerprint of the executable: where it really is and when it was last changed. Claude
    /// Code updates itself by pointing a link at a new file, which changes both.
    public struct Signature: Sendable, Equatable, Codable {
        /// Where the executable was found (`~/.local/bin/claude`). An update keeps this and changes the
        /// rest; another location is another Claude Code.
        public var location: String
        /// Where it really is, with links followed.
        public var path: String
        public var modified: Date?

        public init(executable: URL) {
            location = executable.path
            let resolved = executable.resolvingSymlinksInPath()
            path = resolved.path
            modified = (try? FileManager.default.attributesOfItem(atPath: resolved.path))?[.modificationDate] as? Date
        }
    }

    /// - Parameter workFolder: an empty folder of this app's own, to run the questions in.
    public static func discover(
        executable: URL, environment: [String: String], workFolder: URL
    ) async -> CLICapabilities {
        try? FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        async let helpText = try? ProcessRunner.run(
            executable, arguments: ["--help"], environment: environment, currentDirectory: workFolder,
            timeout: .seconds(15))
        async let versionText = try? ProcessRunner.run(
            executable, arguments: ["--version"], environment: environment, timeout: .seconds(10))
        async let answer = CLIHandshake.ask(executable: executable, environment: environment, in: workFolder)
        async let events = knownHookEvents(executable: executable, environment: environment, workFolder: workFolder)

        let help = await helpText.flatMap { $0.succeeded ? CLIHelp.parse($0.stdoutString) : nil }
        let handshake = await answer
        let printed = await versionText.flatMap { CLIVersion($0.stdoutString) }
        return CLICapabilities(
            version: printed ?? handshake?.version,
            executable: Signature(executable: executable).path, probedAt: .now,
            help: help.flatMap { $0.options.isEmpty ? nil : $0 }, models: handshake?.models ?? [],
            commands: handshake?.commands ?? [], hookEvents: await events)
    }

    /// Which of the bridge's hook events the CLI knows, found by having it check a plugin that names all
    /// of them (`claude plugin validate`, which reads the files and runs nothing). Nil when it cannot say.
    static func knownHookEvents(executable: URL, environment: [String: String], workFolder: URL) async -> [String]? {
        let candidates = BridgePlugin.events + BridgePlugin.newerEvents
        let folder = workFolder.appendingPathComponent("hook-check", isDirectory: true)
        let hooks = Dictionary(
            uniqueKeysWithValues: candidates.map { event in
                (event, [["hooks": [["type": "command", "command": "/usr/bin/true", "args": [event]]]]])
            })
        let files: [(String, [String: Any])] = [
            (".claude-plugin/plugin.json", ["name": "fingercode-check", "version": "1", "description": "Check"]),
            ("hooks/hooks.json", ["hooks": hooks]),
        ]
        for (path, document) in files {
            let file = folder.appendingPathComponent(path)
            guard let data = try? JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]),
                (try? FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil,
                (try? data.write(to: file, options: .atomic)) != nil
            else { return nil }
        }
        let result = try? await ProcessRunner.run(
            executable, arguments: ["plugin", "validate", folder.path, "--json"], environment: environment,
            currentDirectory: workFolder, timeout: .seconds(20))
        return result.flatMap { hookEvents(inValidation: $0.stdout, among: candidates) }
    }

    /// Reads the events a validation report says the plugin provides hooks for.
    public static func hookEvents(inValidation report: Data, among candidates: [String]) -> [String]? {
        guard let document = try? JSONSerialization.jsonObject(with: report) as? [String: Any],
            let provides = document["provides"] as? [String: Any], let hooks = provides["hooks"] as? [[String: Any]]
        else { return nil }
        let known = Set(hooks.compactMap { $0["event"] as? String })
        // An empty answer for a plugin full of hooks means the report is not what this expects.
        guard !known.isEmpty else { return nil }
        return candidates.filter(known.contains)
    }
}
