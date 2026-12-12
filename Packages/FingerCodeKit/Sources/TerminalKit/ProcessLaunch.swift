import Foundation

/// How a process is started inside a terminal tab.
public struct ProcessLaunch: Sendable, Equatable {
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]
    public var workingDirectory: String
    /// argv[0], when it should differ from the executable path (a leading dash makes a shell a login shell).
    public var processName: String?

    public init(
        executable: String, arguments: [String], environment: [String: String], workingDirectory: String,
        processName: String? = nil
    ) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
        self.processName = processName
    }

    public var environmentList: [String] { environment.map { "\($0.key)=\($0.value)" }.sorted() }
}

extension ProcessLaunch {
    /// A login shell in the project folder.
    public static func shell(projectDirectory: URL, base: [String: String]) -> ProcessLaunch {
        let environment = terminalEnvironment(base: base)
        let shell = environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        return ProcessLaunch(
            executable: shell, arguments: [], environment: environment, workingDirectory: projectDirectory.path,
            processName: "-" + (shell as NSString).lastPathComponent)
    }

    /// The login-shell environment plus what any program in our terminal needs to know about it.
    public static func terminalEnvironment(base: [String: String]) -> [String: String] {
        var environment = base
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "FingerCode"
        environment["TERM_PROGRAM_VERSION"] = nil
        let hasUTF8Locale = ["LC_ALL", "LC_CTYPE", "LANG"].contains { name in
            environment[name].map { $0.uppercased().contains("UTF-8") || $0.uppercased().contains("UTF8") } ?? false
        }
        if !hasUTF8Locale { environment["LANG"] = "en_US.UTF-8" }
        return environment
    }
}
