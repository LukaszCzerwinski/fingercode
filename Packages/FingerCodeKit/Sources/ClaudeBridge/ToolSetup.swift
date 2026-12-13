import FingerCodeCore
import Foundation
import TerminalKit

/// What an installed tool still needs before it is of use.
public enum ToolAttention: Sendable, Equatable {
    /// Claude Code or the GitHub CLI has no account signed in.
    case signedOut
    /// Git has no name or e-mail address to sign commits with.
    case noIdentity
}

/// What the choice of a step depends on.
public struct SetupMachine: Sendable, Equatable {
    public var hasHomebrew: Bool
    /// The user's login shell, as a path.
    public var shell: String
    public var home: String

    public init(hasHomebrew: Bool, shell: String, home: String = NSHomeDirectory()) {
        self.hasHomebrew = hasHomebrew
        self.shell = shell
        self.home = home
    }

    public init(environment: ShellEnvironment) {
        self.init(hasHomebrew: environment.locate("brew") != nil, shell: environment.variables["SHELL"] ?? "/bin/zsh")
    }

    /// The file an interactive login shell reads, written the way the user would type it. Nil for a
    /// shell whose start-up files FingerCode does not know.
    var profile: String? {
        switch (shell as NSString).lastPathComponent {
        case "zsh": "~/.zshrc"
        // Terminals on macOS start Bash as a login shell, which does not read ~/.bashrc.
        case "bash": "~/.bash_profile"
        default: nil
        }
    }
}

/// One thing to do for a tool: a command the user is shown and then runs, in a terminal, by pressing
/// a button. Nothing here is run without that.
public struct SetupStep: Sendable, Equatable, Identifiable {
    public enum Action: String, Sendable {
        case install, addToPath, signIn
    }

    public let kind: ToolStatus.Kind
    public let action: Action
    public let title: String
    /// What the command does and where it puts things, in a sentence or two.
    public let summary: String
    /// Shell text, run with `/bin/bash -c`.
    public let command: String
    /// The tool's own instructions, for doing it another way.
    public let guide: URL
    /// The command only asks macOS to install; the work goes on in a system window after it returns.
    public let continuesInSystemInstaller: Bool

    public var id: String { "\(kind.rawValue).\(action.rawValue)" }

    init(
        _ kind: ToolStatus.Kind, _ action: Action, title: String, summary: String, command: String, guide: String,
        continuesInSystemInstaller: Bool = false
    ) {
        self.kind = kind
        self.action = action
        self.title = title
        self.summary = summary
        self.command = command
        // Literals of this file.
        self.guide = URL(string: guide)!  // swiftlint:disable:this force_unwrapping
        self.continuesInSystemInstaller = continuesInSystemInstaller
    }
}

public enum ToolSetup {
    /// The next thing to do for a tool, or nil when it is ready (or needs something that is not a
    /// command: a missing git identity is a form).
    public static func nextStep(
        for status: ToolStatus, attention: ToolAttention?, on machine: SetupMachine
    ) -> SetupStep? {
        guard let path = status.path else { return install(status.kind, on: machine) }
        if !status.isOnPath, let step = addToPath(status.kind, at: path, on: machine) { return step }
        if attention == .signedOut { return signIn(status.kind, at: path, isOnPath: status.isOnPath) }
        return nil
    }

    static func install(_ kind: ToolStatus.Kind, on machine: SetupMachine) -> SetupStep {
        switch kind {
        case .claude:
            SetupStep(
                .claude, .install, title: "Install Claude Code",
                summary: "Runs Anthropic's own installer. It puts Claude Code in ~/.local/bin, for your account "
                    + "only and without an administrator password, and Claude Code then keeps itself up to date. "
                    + "It shows no progress while it downloads.",
                command: "curl -fsSL https://claude.ai/install.sh | bash",
                guide: "https://code.claude.com/docs/en/setup")
        case .git:
            SetupStep(
                .git, .install, title: "Install Apple's Command Line Tools",
                summary: "Git on a Mac comes with Apple's Command Line Tools. This asks macOS to install them: "
                    + "a system window opens and the download carries on there, for several minutes. "
                    + "\(AppInfo.name) notices when Git is ready.",
                command: "xcode-select --install",
                guide: "https://developer.apple.com/documentation/xcode/installing-the-command-line-tools",
                continuesInSystemInstaller: true)
        case .gh where machine.hasHomebrew:
            SetupStep(
                .gh, .install, title: "Install the GitHub CLI",
                summary: "Installs it with Homebrew, which this Mac already has. This is the way its maintainers "
                    + "recommend, and Homebrew updates it with your other packages.",
                command: "brew install gh",
                guide: "https://github.com/cli/cli/blob/trunk/docs/install_macos.md")
        case .gh:
            SetupStep(
                .gh, .install, title: "Install the GitHub CLI",
                summary: "Downloads the latest release from GitHub's own repository into ~/.local/bin, after "
                    + "checking its checksum and that it is signed by GitHub. No administrator password is needed. "
                    + "This copy does not update itself.",
                command: gitHubCLIDownload,
                guide: "https://github.com/cli/cli/blob/trunk/docs/install_macos.md")
        }
    }

    /// GitHub's Apple developer team, which signs the release binaries.
    static let gitHubTeam = "VEKTX9H2N7"

    /// The release archive, not the installer package: the package is not signed (cli/cli#9139) and
    /// needs an administrator, the binary in the archive is signed and can live in the user's folder.
    static let gitHubCLIDownload = """
        set -euo pipefail
        arch=$(uname -m); if [ "$arch" = x86_64 ]; then arch=amd64; fi
        tag=$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/cli/cli/releases/latest)
        tag=${tag##*/}; version=${tag#v}
        name="gh_${version}_macOS_${arch}"
        cd "$(mktemp -d)"
        echo "Downloading GitHub CLI $version"
        curl -fsSLO "https://github.com/cli/cli/releases/download/$tag/$name.zip"
        curl -fsSLO "https://github.com/cli/cli/releases/download/$tag/gh_${version}_checksums.txt"
        grep "  $name.zip\\$" "gh_${version}_checksums.txt" | shasum -a 256 -c -
        unzip -q "$name.zip"
        codesign --verify --strict \\
          -R='anchor apple generic and certificate leaf[subject.OU] = "\(gitHubTeam)"' "$name/bin/gh"
        echo "Signed by GitHub"
        mkdir -p "$HOME/.local/bin"
        install -m 755 "$name/bin/gh" "$HOME/.local/bin/gh"
        "$HOME/.local/bin/gh" --version
        """

    /// Only for `~/.local/bin`, where Claude Code's installer and the download above put things, and
    /// only for a shell whose start-up file is known.
    static func addToPath(_ kind: ToolStatus.Kind, at path: URL, on machine: SetupMachine) -> SetupStep? {
        guard path.deletingLastPathComponent().path == machine.home + "/.local/bin", let profile = machine.profile
        else { return nil }
        return SetupStep(
            kind, .addToPath, title: "Add ~/.local/bin to your PATH",
            summary: "\(kind.displayName) is in ~/.local/bin, where your shell does not look. \(AppInfo.name) runs "
                + "it from there, but a terminal and the commands a session runs will not find it. "
                + "This adds one line to \(profile).",
            command: "echo 'export PATH=\"$HOME/.local/bin:$PATH\"' >> \(profile)",
            guide: "https://code.claude.com/docs/en/troubleshoot-install")
    }

    static func signIn(_ kind: ToolStatus.Kind, at path: URL, isOnPath: Bool) -> SetupStep? {
        let tool = isOnPath ? kind.rawValue : quoted(path.path)
        switch kind {
        case .claude:
            return SetupStep(
                .claude, .signIn, title: "Sign in to Claude Code",
                summary: "Claude Code signs you in itself: it opens your browser and keeps the login. "
                    + "\(AppInfo.name) takes no part in it and does not see your credentials.",
                command: "\(tool) auth login",
                guide: "https://code.claude.com/docs/en/authentication")
        case .gh:
            return SetupStep(
                .gh, .signIn, title: "Sign in to GitHub",
                summary: "The GitHub CLI asks a few questions in the terminal below, then opens your browser. It "
                    + "can also set Git up to use this login. \(AppInfo.name) takes no part in it and does not "
                    + "see your credentials.",
                command: "\(tool) auth login",
                guide: "https://cli.github.com/manual/gh_auth_login")
        case .git:
            return nil
        }
    }

    /// `text` as one word for a shell.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// The name and address git signs commits with.
public struct GitIdentity: Sendable, Equatable {
    public var name: String
    public var email: String

    public init(name: String = "", email: String = "") {
        self.name = name
        self.email = email
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Git accepts anything; this only catches an empty field and an address that cannot be one.
    public var isUsable: Bool {
        !trimmedName.isEmpty && trimmedEmail.wholeMatch(of: /[^\s@]+@[^\s@]+/) != nil
    }

    /// The arguments of the two `git config` calls that record it for this user's account.
    public var commands: [[String]] {
        [
            ["config", "--global", "user.name", trimmedName],
            ["config", "--global", "user.email", trimmedEmail],
        ]
    }

    /// The same calls as a person would type them, to show before they run.
    public var commandText: String {
        commands.map { "git " + $0.dropLast().joined(separator: " ") + " " + ToolSetup.quoted($0.last ?? "") }
            .joined(separator: "\n")
    }
}

extension ToolchainProbe {
    /// Asks each installed tool whether it is set up: Claude Code and the GitHub CLI whether an account
    /// is signed in, git whether it has an identity. The tools answer about themselves; no credential
    /// is read. A tool that gives no clear answer is left out.
    ///
    /// Not part of `probe`: `gh auth status` tries its token against GitHub, which is a request this
    /// app only causes when the user looks at the setup of their tools.
    public static func attention(
        for tools: [ToolStatus], in environment: ShellEnvironment
    ) async -> [ToolStatus.Kind: ToolAttention] {
        await withTaskGroup(of: (ToolStatus.Kind, ToolAttention?).self) { group in
            for tool in tools {
                guard let path = tool.path else { continue }
                group.addTask { (tool.kind, await attention(tool.kind, at: path, in: environment)) }
            }
            var found: [ToolStatus.Kind: ToolAttention] = [:]
            for await (kind, attention) in group { found[kind] = attention }
            return found
        }
    }

    private static func attention(
        _ kind: ToolStatus.Kind, at path: URL, in environment: ShellEnvironment
    ) async -> ToolAttention? {
        @Sendable func ask(_ arguments: [String]) async -> ProcessResult? {
            try? await ProcessRunner.run(
                path, arguments: arguments, environment: environment.variables,
                currentDirectory: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true), timeout: .seconds(15))
        }
        switch kind {
        case .claude:
            guard let answer = await ask(["auth", "status"]) else { return nil }
            return claudeIsSignedIn(answer.stdoutString) == false ? .signedOut : nil
        case .gh:
            guard let answer = await ask(["auth", "status", "--json", "hosts"]) else { return nil }
            if let signedIn = gitHubIsSignedIn(answer.stdoutString) { return signedIn ? nil : .signedOut }
            // A GitHub CLI from before `--json`: its plain answer says so in words.
            guard let plain = await ask(["auth", "status"]) else { return nil }
            return (plain.stdoutString + plain.stderrString).contains("not logged in") ? .signedOut : nil
        case .git:
            // Exit status 1 with nothing printed is git's "not set"; from the home folder, so that no
            // repository's own configuration answers.
            for key in ["user.name", "user.email"] {
                guard let answer = await ask(["config", key]) else { return nil }
                let value = answer.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
                if answer.status == 1, value.isEmpty { return .noIdentity }
            }
            return nil
        }
    }

    /// Reads `claude auth status`, which prints JSON with `loggedIn`. Nil when it printed something else.
    static func claudeIsSignedIn(_ output: String) -> Bool? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any] else {
            return nil
        }
        return object["loggedIn"] as? Bool
    }

    /// Reads `gh auth status --json hosts`: signed in when any host has an account. Whether that
    /// account's token still works is not judged, since a failed check can also mean no network.
    static func gitHubIsSignedIn(_ output: String) -> Bool? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
            let hosts = object["hosts"] as? [String: Any]
        else { return nil }
        return hosts.values.contains { ($0 as? [Any])?.isEmpty == false }
    }
}
