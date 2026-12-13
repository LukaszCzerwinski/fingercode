import Foundation
import TerminalKit
import Testing

@testable import ClaudeBridge

@Suite struct ToolSetupTests {
    /// A folder with executable files of the given names, removed when the test ends.
    private final class Folder {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("toolsetup-" + UUID().uuidString)

        init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: url) }

        func directory(_ name: String, tools: [String] = [], printing version: String = "1.2.3") throws -> String {
            let directory = url.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for tool in tools {
                let file = directory.appendingPathComponent(tool)
                try Data("#!/bin/sh\necho \(tool) version \(version)\n".utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            }
            return directory.path
        }
    }

    private func places(usual: [String] = [], standIns: String = "/nowhere", developer: [String] = [])
        -> ToolchainProbe.Places
    {
        ToolchainProbe.Places(usual: usual, standIns: standIns, developer: developer)
    }

    @Test func findsAToolOnPath() async throws {
        let folder = try Folder()
        let bin = try folder.directory("bin", tools: ["gh"])
        let status = await ToolchainProbe.probe(
            .gh, in: ShellEnvironment(variables: ["PATH": bin]), places: places())
        #expect(status.path?.path == bin + "/gh")
        #expect(status.version == "1.2.3")
        #expect(status.isOnPath)
    }

    @Test func findsAToolInAUsualFolderThatPathDoesNotLeadTo() async throws {
        let folder = try Folder()
        let local = try folder.directory("local", tools: ["claude"])
        let status = await ToolchainProbe.probe(
            .claude, in: ShellEnvironment(variables: ["PATH": "/nonexistent"]), places: places(usual: [local]))
        #expect(status.path?.path == local + "/claude")
        #expect(!status.isOnPath)
    }

    @Test func aStandInWithNoDeveloperToolsIsNotGitAndIsNotRun() async throws {
        let folder = try Folder()
        // Running this stand-in would leave a file behind.
        let standIns = try folder.directory("usr-bin")
        let trace = folder.url.appendingPathComponent("ran").path
        let file = standIns + "/git"
        try Data("#!/bin/sh\ntouch '\(trace)'\n".utf8).write(to: URL(fileURLWithPath: file))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file)

        let status = await ToolchainProbe.probe(
            .git, in: ShellEnvironment(variables: ["PATH": standIns]),
            places: places(standIns: standIns, developer: [folder.url.path + "/no-tools"]))
        #expect(!status.isInstalled)
        #expect(!FileManager.default.fileExists(atPath: trace))
    }

    @Test func aStandInBackedByDeveloperToolsIsGit() async throws {
        let folder = try Folder()
        let standIns = try folder.directory("usr-bin", tools: ["git"], printing: "2.50.1")
        _ = try folder.directory("tools/usr/bin", tools: ["git"])
        let status = await ToolchainProbe.probe(
            .git, in: ShellEnvironment(variables: ["PATH": standIns]),
            places: places(standIns: standIns, developer: [folder.url.path + "/tools"]))
        #expect(status.path?.path == standIns + "/git")
        #expect(status.version == "2.50.1")
    }

    @Test func aGitFromElsewhereOnPathNeedsNoDeveloperTools() async throws {
        let folder = try Folder()
        let standIns = try folder.directory("usr-bin", tools: ["git"])
        let brew = try folder.directory("brew", tools: ["git"])
        let status = await ToolchainProbe.probe(
            .git, in: ShellEnvironment(variables: ["PATH": standIns + ":" + brew]),
            places: places(standIns: standIns))
        #expect(status.path?.path == brew + "/git")
        #expect(status.isOnPath)
    }

    // MARK: Steps

    private let zsh = SetupMachine(hasHomebrew: false, shell: "/bin/zsh", home: "/Users/someone")

    private func missing(_ kind: ToolStatus.Kind) -> ToolStatus { ToolStatus(kind: kind, path: nil, version: nil) }

    @Test func aMissingToolIsInstalledFirst() {
        let claude = ToolSetup.nextStep(for: missing(.claude), attention: nil, on: zsh)
        #expect(claude?.action == .install)
        #expect(claude?.command == "curl -fsSL https://claude.ai/install.sh | bash")

        let git = ToolSetup.nextStep(for: missing(.git), attention: nil, on: zsh)
        #expect(git?.command == "xcode-select --install")
        #expect(git?.continuesInSystemInstaller == true)
    }

    @Test func theGitHubCLIComesFromHomebrewWhereThereIsOne() {
        var machine = zsh
        machine.hasHomebrew = true
        #expect(ToolSetup.nextStep(for: missing(.gh), attention: nil, on: machine)?.command == "brew install gh")

        let download = ToolSetup.nextStep(for: missing(.gh), attention: nil, on: zsh)?.command ?? ""
        #expect(download.contains("shasum -a 256 -c"))
        #expect(download.contains("codesign --verify"))
        #expect(download.contains(ToolSetup.gitHubTeam))
        #expect(!download.contains("sudo"))
    }

    @Test func aToolOffPathIsPutOnItBeforeSigningIn() {
        let status = ToolStatus(
            kind: .claude, path: URL(fileURLWithPath: "/Users/someone/.local/bin/claude"), version: "2.1.346",
            isOnPath: false)
        let step = ToolSetup.nextStep(for: status, attention: .signedOut, on: zsh)
        #expect(step?.action == .addToPath)
        #expect(step?.command == "echo 'export PATH=\"$HOME/.local/bin:$PATH\"' >> ~/.zshrc")

        var bash = zsh
        bash.shell = "/bin/bash"
        #expect(ToolSetup.nextStep(for: status, attention: nil, on: bash)?.command.hasSuffix("~/.bash_profile") == true)

        // A shell whose start-up files are not known is left alone, and signing in still works by path.
        var fish = zsh
        fish.shell = "/opt/homebrew/bin/fish"
        let signIn = ToolSetup.nextStep(for: status, attention: .signedOut, on: fish)
        #expect(signIn?.command == "'/Users/someone/.local/bin/claude' auth login")
    }

    @Test func aSignedOutToolSignsInAndAReadyOneNeedsNothing() {
        let gh = ToolStatus(kind: .gh, path: URL(fileURLWithPath: "/opt/homebrew/bin/gh"), version: "2.107.0")
        #expect(ToolSetup.nextStep(for: gh, attention: .signedOut, on: zsh)?.command == "gh auth login")
        #expect(ToolSetup.nextStep(for: gh, attention: nil, on: zsh) == nil)

        let git = ToolStatus(kind: .git, path: URL(fileURLWithPath: "/usr/bin/git"), version: "2.50.1")
        #expect(ToolSetup.nextStep(for: git, attention: .noIdentity, on: zsh) == nil)
    }

    // MARK: Accounts and identity

    @Test func readsWhetherClaudeCodeIsSignedIn() {
        #expect(ToolchainProbe.claudeIsSignedIn(#"{"loggedIn": true, "authMethod": "claude.ai"}"#) == true)
        #expect(ToolchainProbe.claudeIsSignedIn(#"{"loggedIn": false, "authMethod": "none"}"#) == false)
        #expect(ToolchainProbe.claudeIsSignedIn("fake claude 0.0") == nil)
    }

    @Test func readsWhetherTheGitHubCLIHasAnAccount() {
        let signedIn = #"{"hosts":{"github.com":[{"state":"success","active":true,"login":"someone"}]}}"#
        #expect(ToolchainProbe.gitHubIsSignedIn(signedIn) == true)
        #expect(ToolchainProbe.gitHubIsSignedIn(#"{"hosts":{}}"#) == false)
        #expect(ToolchainProbe.gitHubIsSignedIn("unknown flag: --json") == nil)
    }

    @Test func asksGitForItsIdentity() async throws {
        let folder = try Folder()
        let bin = try folder.directory("bin")
        let file = bin + "/git"
        // Knows a name and no address.
        try Data("#!/bin/sh\nif [ \"$2\" = user.name ]; then echo Someone; else exit 1; fi\n".utf8)
            .write(to: URL(fileURLWithPath: file))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file)
        let git = ToolStatus(kind: .git, path: URL(fileURLWithPath: file), version: nil)
        let found = await ToolchainProbe.attention(for: [git], in: ShellEnvironment(variables: ["PATH": bin]))
        #expect(found[.git] == .noIdentity)
    }

    @Test func aGitIdentityNeedsANameAndAnAddress() {
        #expect(!GitIdentity(name: " ", email: "a@b.example").isUsable)
        #expect(!GitIdentity(name: "Ada", email: "not an address").isUsable)
        let identity = GitIdentity(name: " Ada O'Neil ", email: "ada@example.org ")
        #expect(identity.isUsable)
        #expect(identity.commands[0] == ["config", "--global", "user.name", "Ada O'Neil"])
        #expect(
            identity.commandText
                == "git config --global user.name 'Ada O'\\''Neil'\ngit config --global user.email 'ada@example.org'")
    }
}
