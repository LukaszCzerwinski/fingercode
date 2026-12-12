import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct CLIBriefingTests {
    private var capabilities: CLICapabilities {
        CLICapabilities(
            version: CLIVersion("2.1.350"),
            help: CLIHelp(options: [
                CLIHelp.Option(
                    names: ["--effort"], takesValue: true, isVariadic: false, choices: ["low", "ultracode"], summary: ""
                ),
                CLIHelp.Option(
                    names: ["--permission-mode"], takesValue: true, isVariadic: false, choices: ["manual", "review"],
                    summary: ""),
            ]), models: [CLIModel(value: "opus", displayName: "Opus 6")])
    }

    @Test func theRequestGivesTheModelNoToolsAndAsksAboutWhatHasNoWordsHere() {
        let arguments = CLIBriefingRequest.arguments(model: "haiku")
        let tools = arguments.firstIndex(of: "--tools")
        #expect(tools.map { arguments[$0 + 1] } == "")
        #expect(tools.map { arguments[$0 + 2].hasPrefix("--") } == true)
        #expect(arguments.contains("--safe-mode") && arguments.contains("--no-session-persistence"))
        #expect(arguments.suffix(2) == ["--model", "haiku"])
        #expect(!CLIBriefingRequest.arguments(model: nil).contains("--model"))
        let release = CLIChangelog.Release(
            version: CLIVersion("2.1.350")!, entries: [CLIChangelog.entry("Added the `review` permission mode")])
        let prompt = CLIBriefingRequest.prompt(
            for: .init(capabilities: capabilities, changes: nil, releases: [release], issues: []))
        #expect(prompt.contains("## 2.1.350") && prompt.contains("Added the `review` permission mode"))
        #expect(prompt.contains("effort \"ultracode\"") && prompt.contains("mode \"review\""))
        #expect(!prompt.contains("effort \"low\""))
    }

    @Test func theNotesLeaveOutOtherPlacesAndDropOldFixesFirst() throws {
        let newer = CLIChangelog.Release(
            version: try #require(CLIVersion("2.1.346")),
            entries: [
                CLIChangelog.entry("Fixed a newer thing"),
                CLIChangelog.entry("[VSCode] Added a panel"),
                CLIChangelog.entry("Changed `claude -p` with JSON output to exit with status 1"),
            ])
        let older = CLIChangelog.Release(
            version: try #require(CLIVersion("2.1.345")),
            entries: [CLIChangelog.entry("Fixed an older thing"), CLIChangelog.entry("Added a command")])
        let all = CLIBriefingRequest.notes(of: [newer, older], limit: 10)
        #expect(
            all[newer.version]?.map(\.text) == [
                "Changed `claude -p` with JSON output to exit with status 1", "Fixed a newer thing",
            ])
        #expect(all[older.version]?.map(\.text) == ["Added a command", "Fixed an older thing"])
        // Three places: what touches FingerCode and what is new come before any fix, and the newer fix
        // before the older one.
        let three = CLIBriefingRequest.notes(of: [newer, older], limit: 3)
        #expect(three[newer.version]?.count == 2 && three[older.version]?.map(\.text) == ["Added a command"])
        let prompt = CLIBriefingRequest.prompt(
            for: .init(capabilities: capabilities, changes: nil, releases: [newer, older], issues: []))
        #expect(prompt.contains("- [FingerCode relies on: print mode] Changed `claude -p`"))
        #expect(!prompt.contains("Added a panel"))
    }

    @Test func theAnswerIsCutToLengthAndExplainsOnlyWhatTheCLIOffers() throws {
        let body: [String: Any] = [
            "headline": "Review mode arrives.",
            "highlights": (1...12).map {
                ["kind": $0 == 1 ? "new" : "odd", "title": "Title \($0)", "detail": "Detail"]
            },
            "explanations": [
                ["subject": "mode", "name": "review", "text": String(repeating: "long ", count: 80)],
                ["subject": "mode", "name": "made-up", "text": "Not a mode the CLI lists"],
                ["subject": "effort", "name": "ultracode", "text": "The highest level."],
                ["subject": "nonsense", "name": "review", "text": "x"],
            ],
        ]
        let envelope: [String: Any] = ["type": "result", "is_error": false, "structured_output": body]
        let version = try #require(CLIVersion("2.1.350"))
        let briefing = try #require(
            CLIBriefingRequest.parse(
                try JSONSerialization.data(withJSONObject: envelope), version: version, model: "haiku",
                capabilities: capabilities))
        #expect(briefing.highlights.count == 8)
        #expect(briefing.highlights[0].kind == .new && briefing.highlights[1].kind == .changed)
        #expect(briefing.explanations.map(\.name) == ["review", "ultracode"])
        #expect(try #require(briefing.explanation(.mode, "review")).count <= 160)
        #expect(briefing.explanation(.mode, "made-up") == nil)

        // The same as text in a code fence, when the CLI gives no structured output.
        let text =
            "```json\n" + String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self) + "\n```"
        let fenced = try JSONSerialization.data(withJSONObject: ["result": text])
        #expect(
            CLIBriefingRequest.parse(fenced, version: version, model: nil, capabilities: capabilities)?.headline
                == "Review mode arrives.")
        // 2.1.341 prints every message of the run as one array, the result last.
        let run: [[String: Any]] = [["type": "system", "subtype": "init"], ["type": "assistant"], envelope]
        #expect(
            CLIBriefingRequest.parse(
                try JSONSerialization.data(withJSONObject: run), version: version, model: nil,
                capabilities: capabilities)?.highlights.count == 8)
        let failed = try JSONSerialization.data(withJSONObject: ["is_error": true, "result": "Not logged in"])
        #expect(CLIBriefingRequest.parse(failed, version: version, model: nil, capabilities: capabilities) == nil)
        #expect(
            CLIBriefingRequest.parse(Data("oops".utf8), version: version, model: nil, capabilities: capabilities) == nil
        )
    }
}

@Suite struct CLIUpdateTests {
    @Test func theUpdateLinesOfTheDoctorReportAreRead() {
        let report = """
            \u{1B}[1mClaude Code doctor\u{1B}[0m

            Running: native (2.1.341)
            Config install method: native
            Auto-updates: enabled
            Auto-update channel: latest
            Last update attempt: success → 2.1.341 (2026-12-09)
            """
        let status = CLIUpdate.parseStatus(report)
        #expect(status.installMethod == "native" && status.channel == "latest")
        #expect(status.updatesItself == true)
        #expect(status.lastAttempt == "success → 2.1.341 (2026-12-09)")
        let off = CLIUpdate.parseStatus("Auto-updates: disabled (set by env: DISABLE_AUTOUPDATER)\n")
        #expect(off.updatesItself == false && off.channel == nil)
        #expect(CLIUpdate.parseStatus("").updatesItself == nil)
        // An npm copy beside a native install, as `claude doctor` of 2.1.340 printed it.
        let npm = CLIUpdate.parseStatus(
            """
            Running: npm-global (2.1.340)
            Config install method: native
            Auto-updates: enabled

            1 warning found
            - Can't auto-update: npm global folder isn't writable
              Fix: Run claude install to switch to the native installer (no sudo)
            """)
        #expect(npm.installMethod == "npm-global")
        #expect(
            npm.obstacle == "Can't auto-update: npm global folder isn't writable. "
                + "Run claude install to switch to the native installer (no sudo)")
        #expect(status.obstacle == nil)
        // Its updater would rewrite the record of the native install; the user's own install is not another.
        #expect(npm.isAnotherInstall && !status.isAnotherInstall)
        let global = CLIUpdate.parseStatus("Running: npm-global (2.1.340)\nConfig install method: global\n")
        #expect(!global.isAnotherInstall)
        let brew = CLIUpdate.parseStatus("Running: package-manager (2.1.332)\nConfig install method: unknown\n")
        #expect(!brew.isAnotherInstall)
    }
}

@Suite struct CLIProbeTests {
    /// How the three ways of installing Claude Code look to the fingerprint after an update: the native
    /// one and Homebrew point a link at a new file, npm writes a new file in the same place.
    @Test func anUpdateChangesTheFingerprintHoweverClaudeCodeWasInstalled() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "fingerprint-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let old = root.appending(path: "Caskroom/claude-code/1.0.0/claude")
        let new = root.appending(path: "Caskroom/claude-code/1.0.1/claude")
        let link = root.appending(path: "bin/claude")
        for file in [old, new, link] {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try Data("old".utf8).write(to: old)
        try Data("new".utf8).write(to: new)
        try files.createSymbolicLink(at: link, withDestinationURL: old)
        let linked = CLIProbe.Signature(executable: link)
        #expect(linked == CLIProbe.Signature(executable: link))
        try files.removeItem(at: link)
        try files.createSymbolicLink(at: link, withDestinationURL: new)
        let relinked = CLIProbe.Signature(executable: link)
        #expect(relinked != linked && relinked.location == linked.location && relinked.path != linked.path)

        let written = CLIProbe.Signature(executable: old)
        try Data("newer".utf8).write(to: old)
        try files.setAttributes([.modificationDate: Date.now.addingTimeInterval(60)], ofItemAtPath: old.path)
        let rewritten = CLIProbe.Signature(executable: old)
        #expect(rewritten != written && rewritten.path == written.path)
    }

    /// The whole reading against the fake CLI of this repository: no model, no network.
    @Test func aReadingOfTheFakeCLIAndOfItsUpdate() async throws {
        let fake = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Tools/fake-claude").standardizedFileURL
        try #require(FileManager.default.isExecutableFile(atPath: fake.path))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fb-probe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var environment = ProcessInfo.processInfo.environment
        environment["CLAUDE_CONFIG_DIR"] = folder.path
        environment["FAKE_CLAUDE_VERSION"] = "9.1.4"
        let old = await CLIProbe.discover(executable: fake, environment: environment, workFolder: folder)
        #expect(old.version == CLIVersion("9.1.4"))
        #expect(old.effortLevels == ["low", "medium", "high", "xhigh", "max"])
        #expect(old.models.map(\.value) == ["default", "opus", "sonnet", "haiku", "claude-opus-5"])
        #expect(old.hookEvents == BridgePlugin.events + BridgePlugin.newerEvents)
        #expect(old.accepts("--chrome"))

        environment["FAKE_CLAUDE_VERSION"] = "9.2.0"
        let new = await CLIProbe.discover(executable: fake, environment: environment, workFolder: folder)
        let changes = CLIChanges(from: old, to: new)
        #expect(changes.models.added == ["Nova 1"] && changes.effortLevels.added == ["ultra"])
        #expect(changes.permissionModes.added == ["review"] && changes.commands.added == ["recap-day"])
        // The newer fake no longer lists --chrome: said as a limit, and left off the command line.
        #expect(changes.options.removed == ["--chrome", "--no-chrome"])
        #expect(!new.accepts("--chrome") && new.accepts("--effort"))
        #expect(CLICompatibility.issues(for: new).map(\.id) == ["missing--chrome"])
        #expect(CLICompatibility.issues(for: old).isEmpty)
        #expect(
            ClaudeLaunch.PermissionMode.offered(by: new.permissionModes).map(\.rawValue).suffix(2) == [
                "review", "bypassPermissions",
            ])

        let material = CLIBriefingRequest.Material(capabilities: new, changes: changes, releases: [], issues: [])
        let briefing = try await CLIBriefingRequest.run(
            executable: fake, environment: environment, in: folder, material: material, model: "haiku"
        ).get()
        #expect(briefing.version == CLIVersion("9.2.0") && briefing.highlights.count == 2)
        #expect(briefing.explanations.map(\.name) == ["ultra", "review"])
        let status = await CLIUpdate.status(executable: fake, environment: environment)
        #expect(status?.channel == "latest")
    }
}
