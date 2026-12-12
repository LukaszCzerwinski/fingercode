import Foundation
import TerminalKit
import Testing

@testable import ClaudeBridge

@Suite struct ClaudeLaunchTests {
    let claude = URL(fileURLWithPath: "/opt/bin/claude")
    let project = URL(fileURLWithPath: "/work/app")
    let session = UUID(uuidString: "6F1C2B8E-0000-4000-8000-0123456789AB")!
    let tab = UUID()

    @Test func newSessionPinsTheSessionIDSoItCanBeResumedLater() {
        let launch = ClaudeLaunch.make(
            executable: claude, mode: .new(sessionID: session), projectDirectory: project, base: [:], tabID: tab,
            renderer: .classic)
        #expect(launch.executable == "/opt/bin/claude")
        #expect(launch.arguments == ["--session-id", "6f1c2b8e-0000-4000-8000-0123456789ab"])
        #expect(launch.workingDirectory == "/work/app")
    }

    @Test func optionsBecomeFlagsAndThePromptNeverFollowsAFlagThatTakesSeveralValues() {
        let options = ClaudeLaunch.Options(
            additionalDirectories: [URL(fileURLWithPath: "/work/api"), URL(fileURLWithPath: "/work/my lib")],
            model: "sonnet", permissionMode: .acceptEdits, initialPrompt: "  Fix the login test\nand run it  ")
        let launch = ClaudeLaunch.make(
            executable: claude, mode: .new(sessionID: session), projectDirectory: project, base: [:], tabID: tab,
            renderer: .classic, options: options)
        #expect(
            launch.arguments == [
                "--add-dir", "/work/api", "--add-dir", "/work/my lib", "--session-id",
                "6f1c2b8e-0000-4000-8000-0123456789ab", "--model", "sonnet", "--permission-mode", "acceptEdits",
                "Fix the login test\nand run it",
            ])
        let bare = ClaudeLaunch.make(
            executable: claude, mode: .new(sessionID: session), projectDirectory: project, base: [:], tabID: tab,
            renderer: .classic,
            options: .init(additionalDirectories: [URL(fileURLWithPath: "/work/api")], initialPrompt: "--help me"))
        #expect(bare.arguments.suffix(3) == ["--session-id", "6f1c2b8e-0000-4000-8000-0123456789ab", " --help me"])
    }

    @Test func aWorkspaceSessionLoadsTheOtherFoldersMemoryAndGetsItsNote() {
        var options = ClaudeLaunch.Options(
            additionalDirectories: [URL(fileURLWithPath: "/work/api")], initialPrompt: "Add a field")
        options.loadsAdditionalMemory = true
        options.appendedSystemPrompt = "  Workspace: app and api.  "
        let launch = ClaudeLaunch.make(
            executable: claude, mode: .resume(sessionID: session), projectDirectory: project,
            base: ["CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD": "0"], tabID: tab, renderer: .classic,
            options: options)
        #expect(launch.environment["CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD"] == "1")
        #expect(
            launch.arguments == [
                "--add-dir", "/work/api", "--resume", "6f1c2b8e-0000-4000-8000-0123456789ab",
                "--append-system-prompt", "Workspace: app and api.", "Add a field",
            ])
        // Without other folders nothing is set, and the user's own value stays.
        options.additionalDirectories = []
        let alone = ClaudeLaunch.make(
            executable: claude, mode: .resume(sessionID: session), projectDirectory: project,
            base: ["CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD": "0"], tabID: tab, renderer: .classic,
            options: options)
        #expect(alone.environment["CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD"] == "0")
    }

    @Test func effortAndNameBecomeFlagsOnResumeToo() {
        let options = ClaudeLaunch.Options(model: "opus", permissionMode: .plan, effort: .xhigh, name: " Login fix ")
        let launch = ClaudeLaunch.make(
            executable: claude, mode: .resume(sessionID: session), projectDirectory: project, base: [:], tabID: tab,
            renderer: .classic, options: options)
        #expect(
            launch.arguments == [
                "--resume", "6f1c2b8e-0000-4000-8000-0123456789ab", "--model", "opus", "--permission-mode", "plan",
                "--effort", "xhigh", "--name", "Login fix",
            ])
    }

    @Test func chromeIsTurnedOnOrOffOnlyWhenChosen() {
        func arguments(chrome: Bool?) -> [String] {
            var options = ClaudeLaunch.Options()
            options.chrome = chrome
            return ClaudeLaunch.make(
                executable: claude, mode: .resume(sessionID: session), projectDirectory: project, base: [:],
                tabID: tab, renderer: .classic, options: options
            ).arguments
        }
        #expect(arguments(chrome: true).contains("--chrome"))
        #expect(arguments(chrome: false).contains("--no-chrome"))
        #expect(!arguments(chrome: nil).contains { $0.contains("chrome") })
    }

    @Test func serversTurnedOffBecomeOneDisallowedToolsValue() {
        var options = ClaudeLaunch.Options(initialPrompt: "Hello")
        options.disallowedTools = ["claude.ai Gmail", "plugin:supabase:supabase", "docs"].map(
            MCPToolName.rule(forServer:))
        let launch = ClaudeLaunch.make(
            executable: claude, mode: .new(sessionID: session), projectDirectory: project, base: [:], tabID: tab,
            renderer: .classic, options: options)
        let flag = launch.arguments.firstIndex(of: "--disallowedTools")
        #expect(flag.map { launch.arguments[$0 + 1] } == "mcp__claude_ai_Gmail,mcp__plugin_supabase_supabase,mcp__docs")
        // The option takes several values: a single-value flag must stand between it and the prompt.
        #expect(flag == 0)
        #expect(launch.arguments.suffix(3) == ["--session-id", "6f1c2b8e-0000-4000-8000-0123456789ab", "Hello"])
    }

    @Test func permissionModesAreReadFromTheEventsSpelling() {
        #expect(ClaudeLaunch.PermissionMode(reported: "default") == .manual)
        #expect(ClaudeLaunch.PermissionMode(reported: "acceptEdits") == .acceptEdits)
        #expect(ClaudeLaunch.PermissionMode(reported: "bypassPermissions") == .bypassPermissions)
        #expect(ClaudeLaunch.PermissionMode.offered(by: []).last == .bypassPermissions)
        // A mode this app has never heard of is kept, with a name made from its value.
        #expect(ClaudeLaunch.PermissionMode(reported: "reviewFirst")?.title == "Review first")
        #expect(ClaudeLaunch.PermissionMode(rawValue: "--flag") == nil)
        #expect(ClaudeLaunch.Effort(rawValue: "") == nil)
    }

    @Test func aForkResumesTheSourceUnderANewID() {
        let launch = ClaudeLaunch.make(
            executable: claude, mode: .fork(source: "abc-123", sessionID: session), projectDirectory: project,
            base: [:], tabID: tab, renderer: .classic)
        #expect(
            launch.arguments == [
                "--resume", "abc-123", "--fork-session", "--session-id", "6f1c2b8e-0000-4000-8000-0123456789ab",
            ])
    }

    @Test func resumeUsesTheSameID() {
        let launch = ClaudeLaunch.make(
            executable: claude, mode: .resume(sessionID: session), projectDirectory: project, base: [:], tabID: tab,
            renderer: .classic)
        #expect(launch.arguments == ["--resume", "6f1c2b8e-0000-4000-8000-0123456789ab"])
    }

    @Test func nestedSessionMarkersAreRemovedAndTheRestOfTheEnvironmentIsKept() {
        let base = [
            "PATH": "/usr/bin", "CLAUDECODE": "1", "CLAUDE_CODE_CHILD_SESSION": "1", "CLAUDE_CODE_SESSION_ID": "x",
            "ANTHROPIC_MODEL": "kept-as-the-user-set-it", "CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN": "1",
        ]
        let launch = ClaudeLaunch.make(
            executable: claude, mode: .new(sessionID: session), projectDirectory: project, base: base, tabID: tab,
            renderer: .fullscreen)
        let environment = launch.environment
        #expect(environment["CLAUDECODE"] == nil)
        #expect(environment["CLAUDE_CODE_CHILD_SESSION"] == nil)
        #expect(environment["CLAUDE_CODE_SESSION_ID"] == nil)
        #expect(environment["CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN"] == nil)
        #expect(environment["PATH"] == "/usr/bin")
        #expect(environment["ANTHROPIC_MODEL"] == "kept-as-the-user-set-it")
        #expect(environment["CLAUDE_CODE_NO_FLICKER"] == "1")
        #expect(environment["FORCE_HYPERLINK"] == "1")
        #expect(environment["FINGERCODE_TAB_ID"] == tab.uuidString)
        #expect(environment["TERM"] == "xterm-256color")
        #expect(environment["COLORTERM"] == "truecolor")
    }

    @Test func classicRendererIsRequestedExplicitly() {
        let launch = ClaudeLaunch.make(
            executable: claude, mode: .new(sessionID: session), projectDirectory: project, base: [:], tabID: tab,
            renderer: .classic)
        #expect(launch.environment["CLAUDE_CODE_NO_FLICKER"] == "0")
    }

    @Test func localeFallsBackToUTF8OnlyWhenNoneIsSet() {
        #expect(ProcessLaunch.terminalEnvironment(base: [:])["LANG"] == "en_US.UTF-8")
        #expect(ProcessLaunch.terminalEnvironment(base: ["LANG": "pl_PL.UTF-8"])["LANG"] == "pl_PL.UTF-8")
        #expect(ProcessLaunch.terminalEnvironment(base: ["LANG": "C"])["LANG"] == "en_US.UTF-8")
        #expect(ProcessLaunch.terminalEnvironment(base: ["LC_ALL": "en_GB.utf8", "LANG": "C"])["LANG"] == "C")
    }

    @Test func shellIsALoginShellInTheProject() {
        let launch = ProcessLaunch.shell(projectDirectory: project, base: ["SHELL": "/bin/zsh"])
        #expect(launch.executable == "/bin/zsh")
        #expect(launch.processName == "-zsh")
        #expect(launch.workingDirectory == "/work/app")
    }

    @Test func transcriptLookupFindsASavedConversationInAnyProjectFolder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appendingPathComponent("projects/-work-app")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(!ClaudeLaunch.hasTranscript(sessionID: session, claudeDirectory: directory))
        try Data().write(to: folder.appendingPathComponent("6f1c2b8e-0000-4000-8000-0123456789ab.jsonl"))
        #expect(ClaudeLaunch.hasTranscript(sessionID: session, claudeDirectory: directory))
    }
}

@Suite struct ClaudeLaunchBridgeTests {
    @Test func theBridgeIsPassedPerProcess() {
        let bridge = ClaudeLaunch.Bridge(
            pluginDirectory: URL(fileURLWithPath: "/support dir/bridge/fingercode-bridge"), eventSocket: "/run/e.sock")
        let id = UUID()
        for mode in [ClaudeLaunch.Mode.new(sessionID: id), .resume(sessionID: id)] {
            let launch = ClaudeLaunch.make(
                executable: URL(fileURLWithPath: "/bin/claude"), mode: mode,
                projectDirectory: URL(fileURLWithPath: "/p"), base: ["FINGERCODE_EVENT_SOCKET": "/stale"],
                tabID: UUID(), renderer: .classic, bridge: bridge)
            #expect(launch.arguments.suffix(2) == ["--plugin-dir", "/support dir/bridge/fingercode-bridge"])
            #expect(launch.environment["FINGERCODE_EVENT_SOCKET"] == "/run/e.sock")
        }
    }

    @Test func withoutABridgeNoPluginOrSocketIsPassed() {
        let launch = ClaudeLaunch.make(
            executable: URL(fileURLWithPath: "/bin/claude"), mode: .new(sessionID: UUID()),
            projectDirectory: URL(fileURLWithPath: "/p"), base: ["FINGERCODE_EVENT_SOCKET": "/stale"],
            tabID: UUID(), renderer: .classic)
        #expect(!launch.arguments.contains("--plugin-dir"))
        #expect(launch.environment["FINGERCODE_EVENT_SOCKET"] == nil)
    }
}
