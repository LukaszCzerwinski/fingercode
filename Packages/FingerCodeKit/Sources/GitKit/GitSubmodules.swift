import Foundation

public struct GitSubmodule: Sendable, Equatable, Identifiable {
    public enum State: Sendable, Equatable {
        /// Checked out at the commit the parent repository records.
        case upToDate
        /// Registered but not cloned yet.
        case uninitialized
        /// Checked out at a different commit than the one recorded.
        case modified
        /// The recorded commit itself is in conflict.
        case conflicted
    }

    /// Path relative to the directory that was asked.
    public let path: String
    /// The commit checked out in the submodule, or the recorded one while it is uninitialized.
    public let commit: String
    public let state: State
    /// `git describe` of the checked-out commit, such as `v1.2-3-gabc1234`, when the submodule is cloned.
    public let description: String?

    public var id: String { path }

    /// Parses `git submodule status`: a state character, the commit, the path and a description in brackets.
    static func parse(_ text: String) -> [GitSubmodule] {
        text.split(separator: "\n").compactMap { line in
            guard let marker = line.first else { return nil }
            let state: State
            switch marker {
            case " ": state = .upToDate
            case "-": state = .uninitialized
            case "+": state = .modified
            case "U": state = .conflicted
            default: return nil
            }
            let fields = line.dropFirst().split(separator: " ", maxSplits: 1)
            guard fields.count == 2 else { return nil }
            var path = fields[1]
            var description: String?
            if path.hasSuffix(")"), let open = path.range(of: " (", options: .backwards) {
                description = String(path[open.upperBound...].dropLast())
                path = path[..<open.lowerBound]
            }
            return GitSubmodule(path: String(path), commit: String(fields[0]), state: state, description: description)
        }
    }
}

extension GitClient {
    /// The submodules and how they stand: `git submodule status`.
    public func submodules(recursive: Bool = false, at directory: URL) async throws -> [GitSubmodule] {
        let arguments = ["submodule", "status"] + (recursive ? ["--recursive"] : [])
        let data = try await checked(arguments, in: directory, timeout: .seconds(120))
        return GitSubmodule.parse(String(decoding: data, as: UTF8.self))
    }

    /// Clones missing submodules and checks out the recorded commits: `git submodule update --init`.
    public func updateSubmodules(
        recursive: Bool = true, timeout: Duration = GitClient.networkTimeout, at directory: URL
    ) async throws {
        let arguments = ["submodule", "update", "--init"] + (recursive ? ["--recursive"] : [])
        try await checked(arguments, in: directory, timeout: timeout)
    }
}
