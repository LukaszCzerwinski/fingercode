import FingerCodeCore
import Foundation

/// The user's login-shell environment. GUI apps do not inherit the shell's PATH,
/// so every child process (claude, git, gh, shells) is spawned with this instead.
public struct ShellEnvironment: Sendable, Equatable {
    public var variables: [String: String]

    public init(variables: [String: String]) {
        self.variables = variables
    }

    public var searchPaths: [String] {
        (variables["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
    }

    /// Resolves an executable name against PATH, like `which`.
    public func locate(_ tool: String) -> URL? {
        for directory in searchPaths {
            let candidate = URL(fileURLWithPath: directory).appendingPathComponent(tool)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    static let marker = "__FINGERCODE_ENV_BEGIN__"

    /// Parses the output of `echo <marker>; env -0`, ignoring anything rc files printed before the marker.
    public static func parse(_ output: Data) -> [String: String]? {
        let text = String(decoding: output, as: UTF8.self)
        guard let range = text.range(of: marker + "\n") else { return nil }
        var variables: [String: String] = [:]
        for entry in text[range.upperBound...].split(separator: "\0") {
            guard let equals = entry.firstIndex(of: "=") else { continue }
            variables[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
        }
        return variables.isEmpty ? nil : variables
    }

    /// Captures the environment by running the user's shell as an interactive login shell.
    /// Falls back to the app's own environment if the shell misbehaves or times out.
    public static func capture(timeout: Duration = .seconds(8)) async -> ShellEnvironment {
        let inherited = ProcessInfo.processInfo.environment
        let shell = inherited["SHELL"] ?? "/bin/zsh"
        do {
            let result = try await ProcessRunner.run(
                URL(fileURLWithPath: shell),
                arguments: ["-lic", "echo \(marker); /usr/bin/env -0"],
                environment: inherited,
                timeout: timeout)
            if let variables = parse(result.stdout) {
                return ShellEnvironment(variables: variables)
            }
            Log.process.warning("Login shell printed no environment; using inherited environment")
        } catch {
            Log.process.warning("Login shell capture failed: \(String(describing: error))")
        }
        return ShellEnvironment(variables: inherited)
    }
}
