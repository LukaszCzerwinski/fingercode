import Foundation
import Testing

@testable import ClaudeBridge

/// The fixtures are what Claude Code printed: 2.1.341 on 2026-12-10 and 2.1.346 on 2026-12-12 (written by
/// `claude-code-check --save`). Its `--help`, its answer to the control protocol's first message (the
/// account left out), and a `plugin validate --json` report; that of 2.1.346 checks every bridge event.
private func fixture(_ name: String) throws -> Data {
    let resources = try #require(Bundle.module.resourceURL)
    return try Data(contentsOf: resources.appendingPathComponent("Fixtures/\(name)"))
}

@Suite struct CLIVersionTests {
    @Test func versionsCompareByPartAndReadOutOfWhatTheCLIPrints() throws {
        let version = try #require(CLIVersion("2.1.341 (Claude Code)"))
        #expect(version.description == "2.1.341")
        #expect(try #require(CLIVersion("2.1.99")) < version)
        #expect(try #require(CLIVersion("2.2")) > version)
        #expect(CLIVersion("2.1") == CLIVersion("2.1.0"))
        #expect(CLIVersion("no number here") == nil)
        #expect(try #require(CLIVersion("2.1.294")) < .minimum)
        let coded = try JSONDecoder().decode(CLIVersion.self, from: JSONEncoder().encode(version))
        #expect(coded == version)
    }
}

@Suite struct CLIHelpTests {
    @Test func theRealHelpGivesOptionsTheirChoicesAndTheCommands() throws {
        let help = CLIHelp.parse(String(decoding: try fixture("cli-help-2-1-341.txt"), as: UTF8.self))
        #expect(help.isTrustworthy)
        #expect(help.option("--effort")?.choices == ["low", "medium", "high", "xhigh", "max"])
        #expect(
            help.option("--permission-mode")?.choices
                == ["acceptEdits", "auto", "bypassPermissions", "manual", "dontAsk", "plan"])
        // Both spellings of one option, and whether it swallows what follows.
        #expect(help.option("--disallowed-tools")?.names == ["--disallowedTools", "--disallowed-tools"])
        #expect(help.option("--disallowedTools")?.isVariadic == true)
        #expect(help.option("--add-dir")?.isVariadic == true)
        #expect(help.option("--model")?.isVariadic == false)
        #expect(help.option("--model")?.takesValue == true)
        #expect(help.option("--chrome")?.takesValue == false)
        #expect(help.option("--resume")?.names == ["--resume"])
        // A description that wraps over several lines is one text.
        #expect(help.option("--bare")?.summary.contains("--plugin-dir.") == true)
        #expect(help.option("--bare")?.choices == [])
        #expect(help.hasCommand("update") && help.hasCommand("upgrade") && help.hasCommand("mcp"))
        #expect(help.commands.contains(["plugin", "plugins"]))
        #expect(!help.has("--no-such-option"))
    }

    @Test func aHelpThatIsNotUnderstoodIsNotTakenAsProofOfAnything() {
        let help = CLIHelp.parse("usage: something else entirely\n  --model\n")
        #expect(!help.isTrustworthy)
        let capabilities = CLICapabilities(help: help)
        #expect(capabilities.accepts("--effort"))
        #expect(CLICompatibility.issues(for: capabilities).isEmpty)
    }

    @Test func aNewChoiceIsReadWithoutBeingKnown() {
        let text = """
            Options:
              --effort <level>     Effort level for the current session
                                   (low, medium, high, xhigh, max, ultracode)
              --permission-mode <mode>  Mode (choices: "manual", "plan", "review")
            """
        let help = CLIHelp.parse(text)
        #expect(help.option("--effort")?.choices.last == "ultracode")
        #expect(help.option("--permission-mode")?.choices == ["manual", "plan", "review"])
        let efforts = ClaudeLaunch.Effort.offered(by: help.option("--effort")?.choices ?? [])
        #expect(efforts.last?.rawValue == "ultracode")
        #expect(efforts.last?.title == "Ultracode")
        #expect(efforts.last?.isKnown == false)
        let modes = ClaudeLaunch.PermissionMode.offered(by: help.option("--permission-mode")?.choices ?? [])
        #expect(modes.map(\.rawValue) == ["manual", "plan", "review"])
    }
}

@Suite struct CLIHandshakeTests {
    @Test func theRealAnswerGivesModelsAndCommandsAndNothingAboutTheAccount() throws {
        let data = try fixture("cli-initialize-2-1-341.json")
        // The fixture is one JSON document over several lines; the CLI prints it on one.
        let line = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: data))
        let answer = try #require(CLIHandshake.parse(Data("not json\n".utf8) + line + Data("\n".utf8)))
        #expect(answer.version == CLIVersion("2.1.341"))
        #expect(answer.models.first?.isDefault == true)
        let opus = try #require(answer.models.first { $0.value == "opus" })
        #expect(opus.displayName == "Opus 5.5")
        #expect(opus.resolvedModel == "claude-opus-5-5")
        #expect(opus.effortLevels == ["low", "medium", "high", "xhigh", "max"])
        #expect(opus.supportsFastMode && !opus.isOlder)
        let older = try #require(answer.models.first { $0.value == "claude-opus-4-6" })
        #expect(older.isOlder && older.effortLevels == ["low", "medium", "high", "max"])
        #expect(answer.models.first { $0.value == "claude-haiku-4-5-20251001" }?.effortLevels == [])
        let clear = try #require(answer.commands.first { $0.name == "clear" })
        #expect(clear.aliases == ["reset", "new"])
        // A skill's menu line is used, not the long text written for the model.
        #expect(answer.commands.first { $0.name == "verify" }?.summary == "Try your change and report if it works")
        #expect(answer.commands.allSatisfy { $0.summary.count <= 120 })
    }

    @Test func anAnswerThatIsNotOneIsNil() {
        #expect(CLIHandshake.parse(Data("0.0.0 (fake Claude Code)\n".utf8)) == nil)
        #expect(CLIHandshake.parse(Data(#"{"type":"control_response","response":{"subtype":"error"}}"#.utf8)) == nil)
        // Names that could not go on a command line are dropped.
        let odd =
            #"{"type":"control_response","response":{"subtype":"success","response":{"models":["#
            + #"{"value":"--dangerous flag","displayName":"x"},{"value":"opus[1m]","displayName":"Opus"}]}}}"#
        #expect(CLIHandshake.parse(Data(odd.utf8))?.models.map(\.value) == ["opus[1m]"])
    }

    @Test func theQuestionIsOneLineAndTheProcessIsToldToLoadNothing() throws {
        let request = try #require(
            JSONSerialization.jsonObject(with: CLIHandshake.request) as? [String: Any])
        #expect(request["type"] as? String == "control_request")
        #expect((request["request"] as? [String: Any])?["subtype"] as? String == "initialize")
        #expect(CLIHandshake.request.last == UInt8(ascii: "\n"))
        #expect(CLIHandshake.arguments.contains("--safe-mode"))
        #expect(CLIHandshake.arguments.contains("--no-session-persistence"))
    }
}

@Suite struct CLICapabilitiesTests {
    private func real(_ tag: String = "2-1-341") throws -> CLICapabilities {
        let help = CLIHelp.parse(String(decoding: try fixture("cli-help-\(tag).txt"), as: UTF8.self))
        let data = try fixture("cli-initialize-\(tag).json")
        let line = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: data))
        let answer = try #require(CLIHandshake.parse(line))
        return CLICapabilities(
            version: answer.version, help: help, models: answer.models, commands: answer.commands,
            hookEvents: BridgePlugin.events + BridgePlugin.newerEvents)
    }

    @Test func levelsAndModesComeFromTheCLIAndAModelMayTakeFewer() throws {
        let capabilities = try real()
        #expect(capabilities.effortLevels == ["low", "medium", "high", "xhigh", "max"])
        #expect(
            ClaudeLaunch.PermissionMode.offered(by: capabilities.permissionModes)
                == [.manual, .acceptEdits, .plan, .auto, .dontAsk, .bypassPermissions])
        #expect(capabilities.effortLevels(forModel: "claude-opus-4-6") == ["low", "medium", "high", "max"])
        #expect(capabilities.effortLevels(forModel: "Opus 5.5")?.count == 5)
        #expect(capabilities.effortLevels(forModel: "claude-haiku-4-5-20251001") == nil)
        #expect(capabilities.effortLevels(forModel: "something-else") == nil)
        #expect(CLICompatibility.issues(for: capabilities).isEmpty)
        // With no help, the models' own levels are the list.
        var bare = capabilities
        bare.help = nil
        #expect(bare.effortLevels == ["low", "medium", "high", "xhigh", "max"])
    }

    @Test func theValidationReportSaysWhichHookEventsTheCLIKnows() throws {
        let report = try fixture("cli-plugin-validate-2-1-341.json")
        let known = CLIProbe.hookEvents(
            inValidation: report, among: ["Stop", "NoSuchEventXyz", "PermissionDenied", "SessionEnd"])
        #expect(known == ["Stop", "PermissionDenied"])
        #expect(CLIProbe.hookEvents(inValidation: Data("{}".utf8), among: ["Stop"]) == nil)
        #expect(CLIProbe.hookEvents(inValidation: Data(#"{"provides":{"hooks":[]}}"#.utf8), among: ["Stop"]) == nil)
    }

    @Test func whatANewVersionAddedAndDroppedIsTheDifferenceOfTwoReadings() throws {
        let old = try real()
        var new = old
        new.version = CLIVersion("2.1.350")
        new.models[1].displayName = "Opus 6"
        new.models.append(CLIModel(value: "claude-nova-1", displayName: "Nova 1"))
        new.commands.append(CLICommand(name: "review-pr", summary: "Review a pull request"))
        new.commands.removeAll { $0.name == "heapdump" }
        new.help?.options.removeAll { $0.names.contains("--chrome") }
        new.help?.options.append(
            CLIHelp.Option(names: ["--budget"], takesValue: true, isVariadic: false, choices: [], summary: ""))
        let index = try #require(new.help?.options.firstIndex { $0.names.contains("--effort") })
        new.help?.options[index].choices.append("ultracode")
        let changes = CLIChanges(from: old, to: new)
        #expect(changes.from == CLIVersion("2.1.341") && changes.to == CLIVersion("2.1.350"))
        #expect(changes.models.added == ["Opus 6", "Nova 1"] && changes.models.removed == ["Opus 5.5"])
        #expect(changes.effortLevels.added == ["ultracode"])
        #expect(changes.commands.added == ["review-pr"] && changes.commands.removed == ["heapdump"])
        #expect(changes.options.added == ["--budget"] && changes.options.removed == ["--chrome"])
        #expect(changes.permissionModes.isEmpty && !changes.isEmpty)
        #expect(CLIChanges(from: old, to: old).isEmpty)
        // A reading that failed is not a removal of everything.
        var failed = new
        failed.models = []
        failed.help = nil
        let partial = CLIChanges(from: old, to: failed)
        #expect(partial.models.isEmpty && partial.options.isEmpty && partial.effortLevels.isEmpty)
    }

    /// The first real update the app saw on its own (2.1.341 to 2.1.345 to 2.1.346): one command more,
    /// nothing gone, nothing FingerCode cannot work with, and every bridge event still known.
    @Test func theRealUpdateTo346AddedOneCommandAndTookNothingAway() throws {
        var new = try real("2-1-346")
        new.hookEvents = CLIProbe.hookEvents(
            inValidation: try fixture("cli-plugin-validate-2-1-346.json"),
            among: BridgePlugin.events + BridgePlugin.newerEvents)
        #expect(new.version == CLIVersion("2.1.346"))
        #expect(new.hookEvents == BridgePlugin.events + BridgePlugin.newerEvents)
        let changes = CLIChanges(from: try real(), to: new)
        #expect(changes.commands.added == ["eval-builder"])
        #expect(changes.commands.removed.isEmpty && changes.options.isEmpty && changes.models.isEmpty)
        #expect(changes.effortLevels.isEmpty && changes.permissionModes.isEmpty && changes.hookEvents.isEmpty)
        #expect(CLICompatibility.issues(for: new).isEmpty)
    }

    @Test func droppedOptionsAreNamedAndLeftOffTheCommandLine() throws {
        var capabilities = try real()
        capabilities.help?.options.removeAll { $0.names.contains("--effort") || $0.names.contains("--chrome") }
        let issues = CLICompatibility.issues(for: capabilities)
        #expect(issues.map(\.id) == ["missing--effort", "missing--chrome"])
        #expect(issues.allSatisfy { $0.severity == .limited })
        var options = ClaudeLaunch.Options(model: "opus", effort: .high)
        options.chrome = true
        let launch = ClaudeLaunch.make(
            executable: URL(fileURLWithPath: "/opt/bin/claude"), mode: .new(sessionID: UUID()),
            projectDirectory: URL(fileURLWithPath: "/work"), base: [:], tabID: UUID(), renderer: .classic,
            options: options, capabilities: capabilities)
        #expect(launch.arguments.suffix(2) == ["--model", "opus"])
        #expect(!launch.arguments.contains("--effort") && !launch.arguments.contains("--chrome"))

        capabilities.help?.options.removeAll { $0.names.contains("--session-id") }
        #expect(CLICompatibility.issues(for: capabilities).first?.severity == .broken)
        var old = try real()
        old.version = CLIVersion("2.1.200")
        #expect(CLICompatibility.issues(for: old).map(\.id) == ["minimum-version"])
        var variadic = try real()
        let index = try #require(variadic.help?.options.firstIndex { $0.names.contains("--model") })
        variadic.help?.options[index].isVariadic = true
        #expect(CLICompatibility.issues(for: variadic).map(\.id) == ["variadic--model"])
    }

    @Test func thePluginRegistersNewerEventsOnlyForACLIThatKnowsThem() throws {
        let helper = URL(fileURLWithPath: "/Apps/FingerCode.app/Contents/Helpers/fingercode-hook")
        func events(_ document: [String: Any]) -> Set<String> { Set((document["hooks"] as? [String: Any] ?? [:]).keys) }
        // What the CLI said wins over what its version suggests, both ways.
        let asked = BridgePlugin.hooksDocument(helper: helper, cliVersion: "2.1.300", knownEvents: ["PermissionDenied"])
        #expect(events(asked).contains("PermissionDenied"))
        let refused = BridgePlugin.hooksDocument(helper: helper, cliVersion: "2.1.341", knownEvents: ["Stop"])
        #expect(!events(refused).contains("PermissionDenied") && events(refused).contains("Stop"))
        #expect(events(BridgePlugin.hooksDocument(helper: helper, cliVersion: "2.1.341")).contains("PermissionDenied"))
        #expect(!events(BridgePlugin.hooksDocument(helper: helper, cliVersion: "2.1.340")).contains("PermissionDenied"))
    }
}

@Suite struct CLIChangelogTests {
    private func text() throws -> String { String(decoding: try fixture("cli-changelog-excerpt.md"), as: UTF8.self) }

    @Test func theReleasesBetweenTwoVersionsAreReadNewestFirst() throws {
        let new = try #require(CLIVersion("2.1.341"))
        let releases = CLIChangelog.parse(try text(), after: CLIVersion("2.1.339"), upTo: new)
        #expect(releases.map(\.version.description) == ["2.1.341", "2.1.340"])
        let first = try #require(releases.first?.entries.first)
        #expect(first.kind == .added && first.text.hasPrefix("Added `customHeadersHelper`"))
        let gateway = try #require(releases[1].entries.first { $0.area == "Gateway" })
        #expect(gateway.kind == .added && gateway.text.hasPrefix("Added "))
        #expect(!releases[0].entries(of: .fixed).isEmpty)
        // Without an older version there is one release to show: the installed one.
        #expect(CLIChangelog.parse(try text(), after: nil, upTo: new).map(\.version.description) == ["2.1.341"])
        // A newer release than the installed one is not shown.
        let behind = try #require(CLIVersion("2.1.340"))
        #expect(CLIChangelog.parse(try text(), after: nil, upTo: behind).map(\.version.description) == ["2.1.340"])
        #expect(CLIChangelog.parse(try text(), after: new, upTo: new).isEmpty)
        #expect(CLIChangelog.parse("", after: nil, upTo: new).isEmpty)
    }

    @Test func aNoteIsSortedByItsFirstWord() {
        #expect(CLIChangelog.entry("Fixed images sometimes being dropped").kind == .fixed)
        #expect(CLIChangelog.entry("Improved startup time").kind == .changed)
        #expect(CLIChangelog.entry("Removed the old flag").kind == .removed)
        #expect(CLIChangelog.entry("`/model` now lists more").kind == .other)
        let note = CLIChangelog.entry("VS Code: Fixed the diff view")
        #expect(note.area == "VS Code" && note.kind == .fixed && note.text == "Fixed the diff view")
        let sentence = CLIChangelog.entry("Improved the agents view: while it's open, agents stay ready")
        #expect(sentence.area == nil && sentence.kind == .changed)
        // A colon in the middle of a sentence is not an area.
        #expect(CLIChangelog.entry("Fixed a crash when the path was `a: b` and more words follow here").area == nil)
    }

    /// Lines as 2.1.345 and 2.1.346 wrote them. Before, the bracketed and hyphenated areas were read as
    /// sentences of no kind, so 54 of their 188 notes stood unfolded under "Also".
    @Test func areasInBracketsAndWithHyphensAreReadAndOtherPlacesAreSetApart() {
        let editor = CLIChangelog.entry("[VSCode] Fixed unsent text in a Claude tab being lost when VS Code restarts")
        #expect(editor.area == "VSCode" && editor.kind == .fixed && editor.text.hasPrefix("Fixed unsent"))
        #expect(editor.isElsewhere)
        let web = CLIChangelog.entry("[Claude Code on the web] Added a message box to a running subagent's panel")
        #expect(web.area == "Claude Code on the web" && web.kind == .added && web.isElsewhere)
        let runner = CLIChangelog.entry(
            "Self-hosted runner: Changed (breaking) runners with `--hooks-dir`: the folder is read once")
        #expect(runner.area == "Self-hosted runner" && runner.kind == .changed && runner.isBreaking)
        #expect(runner.isElsewhere && runner.touches == nil)
        let remote = CLIChangelog.entry("[Remote Control] Added the Fast mode switch to the model menu")
        #expect(remote.area == "Remote Control" && !remote.isElsewhere)
        let mac = CLIChangelog.entry("macOS: Fixed `sysctl` failing in the sandbox for values that the sandbox allows")
        #expect(mac.area == "macOS" && mac.kind == .fixed && !mac.isElsewhere)
        #expect(CLIChangelog.entry("Linux: Changed (breaking) the sandbox to start your system's `bwrap`").isBreaking)
        // A bracket that does not open the note, or holds more than a name, is text.
        #expect(CLIChangelog.entry("Fixed `[1m]` models on Bedrock").area == nil)
        #expect(CLIChangelog.entry("[a note, with commas] Fixed it").area == nil)
    }

    @Test func aNoteThatNamesWhatFingerCodeReliesOnIsMarked() {
        func touches(_ text: String) -> String? { CLIChangelog.entry(text).touches }
        #expect(
            touches(
                "Added `model` and `context_window.context_window_size` to what tool, permission and Stop hooks receive"
            ) == "hooks")
        #expect(touches("Fixed background hooks failing silently: you now see when one fails") == "hooks")
        #expect(
            touches("Changed auto mode to check Claude's edits to scripts that your `PreToolUse` hooks run") == "hooks")
        #expect(touches("Fixed `claude agents` showing a resumed background session twice") == "background sessions")
        #expect(touches("Changed `claude -p` with text or JSON output to exit with status 1, not 0") == "print mode")
        #expect(touches("Changed `claude plugin validate` to report files in `bin/` as a note") == "plugin check")
        #expect(
            touches("Changed what happens after Claude asks you a question: other actions no longer run") == "dialogs")
        #expect(touches("Fixed subagents' worktrees staying locked after their background work ended") == "work trees")
        #expect(touches("Improved automatic session titles: they now name the goal of the work") == "session names")
        #expect(touches("Fixed `--add-dir` folders being forgotten on resume") == "session options")
        // Words that only look like it.
        #expect(touches("Fixed Stop and Esc not ending a command that was moved to the background") == nil)
        #expect(touches("Added to OpenTelemetry: each request's cost and context window size") == nil)
        #expect(touches("Fixed Grep missing matches at the end of a line in files with CRLF endings") == nil)
        #expect(touches("Fixed `--add-directory-mode` being ignored") == nil)
        // A note about another editor is not about FingerCode, whatever it names.
        #expect(touches("[VSCode] Fixed a double-click on a collapsed permission prompt's arrow") == nil)
    }
}
