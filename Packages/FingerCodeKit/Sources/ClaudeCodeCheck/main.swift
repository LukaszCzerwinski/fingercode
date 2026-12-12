// claude-code-check: what a new Claude Code means for FingerCode, for whoever works on FingerCode.
//
// The app takes in a new Claude Code on its own (ADR 0009): models, levels, modes, commands, options and
// hook events are read from the installed CLI. What it cannot see is a change that needs new behaviour.
// This runs the app's own reading against the installed CLI and sets it beside the fixtures the code was
// last checked with, tries the other outputs FingerCode reads, and lists the release notes since then
// that name something FingerCode relies on. Nothing reaches a model unless `--summary` is given.
//
//   swift run --package-path Packages/FingerCodeKit claude-code-check [options]
//     --claude <path>   the executable to check (default: `claude` on PATH)
//     --save <folder>   write this version's help, initialize answer (account left out) and hook check
//                       there, named as the fixtures are, to replace them once the code is checked
//     --summary         also ask Claude Code for the app's briefing: one prompt on your account
//
// Exit status: 0 when nothing was lost, 1 when something needs a look (an option, command or event gone,
// a compatibility issue, an output FingerCode reads that no longer parses), 2 on bad usage.

import ClaudeBridge
import FingerCodeCore
import Foundation

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../Tests/ClaudeBridgeTests/Fixtures").standardizedFileURL

struct Options {
    var claude: URL?
    var save: URL?
    var summary = false
}

func usage(_ message: String) -> Never {
    FileHandle.standardError.write(Data("claude-code-check: \(message)\n".utf8))
    exit(2)
}

func readOptions() -> Options {
    var options = Options()
    var arguments = CommandLine.arguments.dropFirst()
    while let argument = arguments.popFirst() {
        switch argument {
        case "--claude":
            guard let path = arguments.popFirst() else { usage("--claude needs a path") }
            options.claude = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        case "--save":
            guard let path = arguments.popFirst() else { usage("--save needs a folder") }
            options.save = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        case "--summary": options.summary = true
        case "-h", "--help":
            print("usage: claude-code-check [--claude <path>] [--save <folder>] [--summary]")
            exit(0)
        default: usage("unknown argument \(argument)")
        }
    }
    return options
}

func findOnPath(_ name: String) -> URL? {
    let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
    return paths.map { URL(fileURLWithPath: String($0)).appendingPathComponent(name) }
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }
}

/// The reading the code was last checked with: the newest `cli-help-<version>.txt` of the fixtures and the
/// answers of the same version beside it.
func baseline() -> CLICapabilities? {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: fixtures.path)) ?? []
    let versions = names.compactMap { name -> CLIVersion? in
        guard name.hasPrefix("cli-help-"), name.hasSuffix(".txt") else { return nil }
        return CLIVersion(name.dropFirst(9).dropLast(4).replacingOccurrences(of: "-", with: "."))
    }
    guard let version = versions.max() else { return nil }
    let tag = version.parts.map(String.init).joined(separator: "-")
    func data(_ name: String) -> Data? { try? Data(contentsOf: fixtures.appendingPathComponent(name)) }
    let help = data("cli-help-\(tag).txt").map { CLIHelp.parse(String(decoding: $0, as: UTF8.self)) }
    let answer = data("cli-initialize-\(tag).json").flatMap(CLIHandshake.parse)
    let events = data("cli-plugin-validate-\(tag).json").flatMap {
        CLIProbe.hookEvents(inValidation: $0, among: BridgePlugin.events + BridgePlugin.newerEvents)
    }
    return CLICapabilities(
        version: version, executable: "fixtures", help: help, models: answer?.models ?? [],
        commands: answer?.commands ?? [], hookEvents: events)
}

func line(_ text: String = "") { print(text) }

func clip(_ text: String, _ limit: Int) -> String {
    text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
}

func run() async -> Int32 {
    let options = readOptions()
    guard let executable = options.claude ?? findOnPath("claude") else { usage("no claude on PATH; give --claude") }
    let environment = ProcessInfo.processInfo.environment
    let work = FileManager.default.temporaryDirectory.appendingPathComponent(
        "claude-code-check-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: work) }
    var needsLook = false

    let reading = await CLIProbe.discover(executable: executable, environment: environment, workFolder: work)
    guard let version = reading.version else {
        line("Could not read a version from \(executable.path).")
        return 1
    }
    line("Claude Code \(version)  \(reading.executable)")
    let events = reading.hookEvents.map {
        "\($0.count) of \(BridgePlugin.events.count + BridgePlugin.newerEvents.count)"
    }
    line(
        "Read: \(reading.models.count) models, \(reading.commands.count) commands, "
            + "\(reading.help?.options.count ?? 0) options, hook events \(events ?? "not read")")
    if reading.models.isEmpty || reading.help == nil || reading.hookEvents == nil {
        line("  A question went unanswered: the app falls back to its own lists for that part.")
        needsLook = true
    }

    let base = baseline()
    let issues = CLICompatibility.issues(for: reading)
    if !reportChanges(from: base, to: reading, issues: issues) { needsLook = true }

    if await !checkOutputs(executable: executable, environment: environment) { needsLook = true }
    let releases = reportNotes(environment: environment, since: base?.version, upTo: version)

    if let folder = options.save { await save(executable: executable, version: version, to: folder, work: work) }

    if options.summary {
        let material = CLIBriefingRequest.Material(
            capabilities: reading, changes: base.map { CLIChanges(from: $0, to: reading) }, releases: releases,
            issues: issues)
        if await !summarise(material, executable: executable, environment: environment, work: work) {
            needsLook = true
        }
    }
    line()
    line(needsLook ? "Needs a look." : "Nothing lost.")
    return needsLook ? 1 : 0
}

/// Prints what the installed CLI added and took away since the fixtures, and what the app cannot work
/// with. False when something was lost.
func reportChanges(from base: CLICapabilities?, to reading: CLICapabilities, issues: [CLICompatibilityIssue]) -> Bool {
    var nothingLost = issues.isEmpty
    line()
    if let base, let from = base.version {
        let changes = CLIChanges(from: base, to: reading)
        line("Since the fixtures (\(from)):" + (changes.isEmpty ? " nothing added or taken away" : ""))
        let parts: [(String, CLIChanges.Difference)] = [
            ("model", changes.models), ("effort", changes.effortLevels), ("mode", changes.permissionModes),
            ("command", changes.commands), ("option", changes.options), ("subcommand", changes.subcommands),
            ("hook event", changes.hookEvents),
        ]
        for (kind, difference) in parts {
            for name in difference.added { line("  + \(kind) \(name)") }
            for name in difference.removed { line("  - \(kind) \(name)") }
            if !difference.removed.isEmpty { nothingLost = false }
        }
    } else {
        line("No fixtures found in \(fixtures.path).")
    }
    for issue in issues { line("  ! \(issue.title). \(issue.detail)") }
    return nothingLost
}

/// Asks Claude Code for the app's briefing and prints it. One prompt on the user's account.
func summarise(
    _ material: CLIBriefingRequest.Material, executable: URL, environment: [String: String], work: URL
) async -> Bool {
    line()
    line("Asking Claude Code for the briefing (one prompt)…")
    switch await CLIBriefingRequest.run(
        executable: executable, environment: environment, in: work, material: material, model: "opus")
    {
    case .success(let briefing):
        line(briefing.headline)
        for item in briefing.highlights { line("  [\(item.kind.rawValue)] \(item.title): \(item.detail)") }
        return true
    case .failure(let failure):
        line("No briefing: \(failure)")
        return false
    }
}

/// Tries the other answers FingerCode reads. False when one no longer parses.
func checkOutputs(executable: URL, environment: [String: String]) async -> Bool {
    var readable = true
    line()
    line("Outputs FingerCode reads:")
    let home = FileManager.default.homeDirectoryForCurrentUser
    let agents = try? await ProcessRunner.run(
        executable, arguments: CLISession.listArguments(under: home), environment: environment, timeout: .seconds(20))
    if let agents, agents.succeeded, let sessions = CLISession.parse(agents.stdout) {
        line("  claude agents --json   read, \(sessions.count) session(s) under the home folder")
    } else {
        line("  claude agents --json   NOT READ: \(clip(agents?.stderrString ?? "did not run", 160))")
        readable = false
    }
    if let status = await CLIUpdate.status(executable: executable, environment: environment),
        status.installMethod != nil
    {
        line(
            "  claude doctor          read: \(status.installMethod ?? "?"), auto-updates \(status.autoUpdates ?? "?"), "
                + "channel \(status.channel ?? "?")")
    } else {
        line("  claude doctor          NOT READ: no Running line")
        readable = false
    }

    return readable
}

/// Lists the release notes since the fixtures that name something FingerCode relies on, or are breaking.
func reportNotes(environment: [String: String], since: CLIVersion?, upTo version: CLIVersion) -> [CLIChangelog.Release]
{
    let home = FileManager.default.homeDirectoryForCurrentUser
    let configured = environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    let claudeDirectory = configured ?? home.appendingPathComponent(".claude", isDirectory: true)
    let since = since.flatMap { $0 < version ? $0 : nil }
    let releases = CLIChangelog.read(
        from: CLIChangelog.file(claudeDirectory: claudeDirectory), after: since, upTo: version, limit: 100)
    let entries = releases.flatMap { release in release.entries.map { (release.version, $0) } }
    line()
    if releases.isEmpty {
        line("No release notes found in \(CLIChangelog.file(claudeDirectory: claudeDirectory).path).")
    } else {
        let elsewhere = entries.filter { $0.1.isElsewhere }.count
        let span = releases.count == 1 ? "\(version)" : "\(releases.last!.version) to \(version)"
        line("Release notes \(span): \(entries.count) notes, \(elsewhere) about other editors, systems or the web")
        let touching = entries.filter { $0.1.touches != nil }
        line("Naming something FingerCode relies on (\(touching.count)):")
        for (release, entry) in touching {
            let name = entry.touches ?? ""
            line("  \(release)  \(name.padding(toLength: 19, withPad: " ", startingAt: 0)) \(clip(entry.text, 110))")
        }
        let breaking = entries.filter { $0.1.isBreaking && !$0.1.isElsewhere }
        if !breaking.isEmpty {
            line("Marked breaking (\(breaking.count)):")
            for (release, entry) in breaking { line("  \(release)  \(clip(entry.text, 130))") }
        }
    }

    return releases
}

/// Writes this version's answers as fixtures would be named. The account, organisation and process
/// fields of the `initialize` answer are left out.
func save(executable: URL, version: CLIVersion, to folder: URL, work: URL) async {
    let tag = version.parts.map(String.init).joined(separator: "-")
    let environment = ProcessInfo.processInfo.environment
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func run(_ arguments: [String], input: Data? = nil) async -> Data? {
        var environment = environment
        // As the app runs it: not as a child of the Claude Code session this may be run from.
        for name in ["CLAUDECODE", "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SESSION_ID"] { environment[name] = nil }
        return try? await ProcessRunner.run(
            executable, arguments: arguments, environment: environment, currentDirectory: work, input: input,
            timeout: .seconds(30)
        ).stdout
    }
    var written: [String] = []
    if let help = await run(["--help"]) {
        try? help.write(to: folder.appendingPathComponent("cli-help-\(tag).txt"))
        written.append("help")
    }
    if let output = await run(CLIHandshake.arguments, input: CLIHandshake.request),
        let line = output.split(separator: UInt8(ascii: "\n")).first(where: { CLIHandshake.parse(Data($0)) != nil }),
        var message = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
        var envelope = message["response"] as? [String: Any], var body = envelope["response"] as? [String: Any]
    {
        // Whatever names the person, their organisation, their folders or this run is left out; a new
        // field of that kind is caught by its name.
        for key in body.keys
        where ["account", "email", "user", "organization", "org_", "uuid", "pid"].contains(
            where: key.lowercased().contains)
        {
            body[key] = nil
        }
        envelope["response"] = body
        message["response"] = envelope
        if let data = try? JSONSerialization.data(withJSONObject: message, options: [.prettyPrinted, .sortedKeys]) {
            let text = String(decoding: data, as: UTF8.self).replacingOccurrences(
                of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
            try? Data(text.utf8).write(to: folder.appendingPathComponent("cli-initialize-\(tag).json"))
            written.append("initialize")
        }
    }
    let plugin = work.appendingPathComponent("hook-check", isDirectory: true)
    if var report = await run(["plugin", "validate", plugin.path, "--json"]) {
        // The check's own temporary folder, not this Mac's.
        report = Data(
            String(decoding: report, as: UTF8.self).replacingOccurrences(of: work.path, with: "/tmp/claude-code-check")
                .utf8)
        try? report.write(to: folder.appendingPathComponent("cli-plugin-validate-\(tag).json"))
        written.append("hook check")
    }
    line()
    line("Saved \(written.joined(separator: ", ")) of \(version) to \(folder.path).")
}

exit(await run())
