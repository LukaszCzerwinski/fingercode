import FingerCodeCore
import Foundation
import TerminalKit

/// One external CLI FingerCode relies on, as found in the user's environment.
public struct ToolStatus: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case claude, git, gh

        public var displayName: String {
            switch self {
            case .claude: "Claude Code"
            case .git: "Git"
            case .gh: "GitHub CLI"
            }
        }

        public var isRequired: Bool { self != .gh }
    }

    public let kind: Kind
    public let path: URL?
    public let version: String?
    /// False when the tool was found in one of the usual folders but the shell's PATH does not lead to
    /// it: FingerCode can run it, a terminal and the programs a session starts cannot.
    public let isOnPath: Bool

    public init(kind: Kind, path: URL?, version: String?, isOnPath: Bool = true) {
        self.kind = kind
        self.path = path
        self.version = version
        self.isOnPath = isOnPath
    }

    public var id: Kind { kind }
    public var isInstalled: Bool { path != nil }
}

/// Apple's developer tools, which is where a Mac's own `git` comes from. `/usr/bin/git` is there on
/// every Mac, but as a stand-in: without Xcode or the Command Line Tools, running it does nothing
/// except make macOS ask whether to install them. So whether it works is read from the disk, and the
/// stand-in is never run to find out.
public enum DeveloperTools {
    public static let standInDirectory = "/usr/bin"

    /// Where the tools can be: what `xcode-select` points at, the Command Line Tools, and Xcode.
    public static func directories() -> [String] {
        let selected = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link")
        return [selected, "/Library/Developer/CommandLineTools", "/Applications/Xcode.app/Contents/Developer"]
            .compactMap { $0 }
    }

    public static func provide(_ tool: String, in directories: [String] = directories()) -> Bool {
        directories.contains { FileManager.default.isExecutableFile(atPath: $0 + "/usr/bin/" + tool) }
    }
}

public enum ToolchainProbe {
    /// Where a tool is looked for besides PATH.
    public struct Places: Sendable {
        /// Folders installers use that a shell may not search: Claude Code's own installer does not
        /// change PATH, so on a new Mac `~/.local/bin` is where it is and PATH does not say so.
        public var usual: [String]
        public var standIns: String
        public var developer: [String]

        public init(
            usual: [String] = [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"],
            standIns: String = DeveloperTools.standInDirectory,
            developer: [String] = DeveloperTools.directories()
        ) {
            self.usual = usual
            self.standIns = standIns
            self.developer = developer
        }
    }

    /// `overrides`: executables to use instead of searching PATH, for people who keep a tool somewhere
    /// unusual and for running against a test double.
    public static func probe(
        in environment: ShellEnvironment, overrides: [ToolStatus.Kind: String] = [:], places: Places = Places()
    ) async -> [ToolStatus] {
        await withTaskGroup(of: ToolStatus.self) { group in
            for kind in ToolStatus.Kind.allCases {
                group.addTask { await probe(kind, in: environment, override: overrides[kind], places: places) }
            }
            var found: [ToolStatus] = []
            for await status in group { found.append(status) }
            return ToolStatus.Kind.allCases.compactMap { kind in found.first { $0.kind == kind } }
        }
    }

    static func probe(
        _ kind: ToolStatus.Kind, in environment: ShellEnvironment, override: String? = nil, places: Places = Places()
    ) async -> ToolStatus {
        let usable = override.flatMap {
            FileManager.default.isExecutableFile(atPath: $0) ? URL(fileURLWithPath: $0) : nil
        }
        let name = kind.rawValue
        // Like `which`, except that a stand-in with nothing behind it is passed over.
        func first(in directories: [String]) -> URL? {
            directories.lazy
                .map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
                .first { FileManager.default.isExecutableFile(atPath: $0.path) && works($0, name, places) }
        }
        let onPath = first(in: environment.searchPaths)
        let elsewhere = first(in: places.usual)
        guard let path = usable ?? onPath ?? elsewhere else {
            return ToolStatus(kind: kind, path: nil, version: nil)
        }
        let result = try? await ProcessRunner.run(
            path, arguments: ["--version"], environment: environment.variables, timeout: .seconds(10))
        let version = result.flatMap { parseVersion($0.stdoutString) }
        return ToolStatus(kind: kind, path: path, version: version, isOnPath: usable != nil || onPath != nil)
    }

    /// False for Apple's stand-in with no developer tools behind it.
    private static func works(_ path: URL, _ name: String, _ places: Places) -> Bool {
        path.deletingLastPathComponent().path != places.standIns || DeveloperTools.provide(name, in: places.developer)
    }

    /// Pulls the first dotted version number out of `--version` output
    /// ("2.1.339 (Claude Code)", "git version 2.50.1", "gh version 2.76.0 (2025-…)").
    public static func parseVersion(_ output: String) -> String? {
        guard let match = output.firstMatch(of: /\d+(\.\d+)+/) else { return nil }
        return String(match.0)
    }
}
