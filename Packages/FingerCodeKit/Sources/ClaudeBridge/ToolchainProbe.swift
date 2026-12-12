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

    public var id: Kind { kind }
    public var isInstalled: Bool { path != nil }
}

public enum ToolchainProbe {
    /// `overrides`: executables to use instead of searching PATH, for people who keep a tool somewhere
    /// unusual and for running against a test double.
    public static func probe(
        in environment: ShellEnvironment, overrides: [ToolStatus.Kind: String] = [:]
    ) async -> [ToolStatus] {
        await withTaskGroup(of: ToolStatus.self) { group in
            for kind in ToolStatus.Kind.allCases {
                group.addTask { await probe(kind, in: environment, override: overrides[kind]) }
            }
            var found: [ToolStatus] = []
            for await status in group { found.append(status) }
            return ToolStatus.Kind.allCases.compactMap { kind in found.first { $0.kind == kind } }
        }
    }

    static func probe(
        _ kind: ToolStatus.Kind, in environment: ShellEnvironment, override: String? = nil
    ) async -> ToolStatus {
        let usable = override.flatMap {
            FileManager.default.isExecutableFile(atPath: $0) ? URL(fileURLWithPath: $0) : nil
        }
        guard let path = usable ?? environment.locate(kind.rawValue) else {
            return ToolStatus(kind: kind, path: nil, version: nil)
        }
        let result = try? await ProcessRunner.run(
            path, arguments: ["--version"], environment: environment.variables, timeout: .seconds(10))
        let version = result.flatMap { parseVersion($0.stdoutString) }
        return ToolStatus(kind: kind, path: path, version: version)
    }

    /// Pulls the first dotted version number out of `--version` output
    /// ("2.1.339 (Claude Code)", "git version 2.50.1", "gh version 2.76.0 (2025-…)").
    public static func parseVersion(_ output: String) -> String? {
        guard let match = output.firstMatch(of: /\d+(\.\d+)+/) else { return nil }
        return String(match.0)
    }
}
