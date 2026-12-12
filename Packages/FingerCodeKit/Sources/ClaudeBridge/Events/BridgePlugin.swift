import Foundation

/// The Claude Code plugin that forwards session events to FingerCode, and lets FingerCode answer the
/// questions a session puts to the user. It is written to FingerCode's own folder and passed to each
/// session with `--plugin-dir`; nothing is installed into `~/.claude` and no settings file is touched.
public enum BridgePlugin {
    public static let name = "fingercode-bridge"

    /// Events the plugin observes; see `hooksDocument`.
    public static let events = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
        "PermissionRequest", "Notification", "Stop", "StopFailure", "SubagentStart", "SubagentStop",
        "PreCompact", "PostCompact", "Elicitation", "ElicitationResult", "SessionEnd",
    ]

    /// Events later CLIs added. They are registered only for a CLI that knows them. The installed one
    /// is asked (`CLIProbe.knownHookEvents`); when it cannot be, its version decides (`newerEventsSince`).
    /// 2.1.341 ignores an event name it does not know, but what an older one does with it is not
    /// something to find out in the user's session.
    public static let newerEvents = ["PermissionDenied"]
    public static let newerEventsSince = [2, 1, 341]

    /// Events whose hook also waits for FingerCode's answer, and the tools they are limited to.
    /// `PreToolUse` runs for every tool call, so there the waiting hook is registered for the two dialog
    /// tools alone and no other call is held up by it.
    public static let answeredEvents: [(event: String, matcher: String?)] = [
        ("PreToolUse", "AskUserQuestion|ExitPlanMode"), ("PermissionRequest", nil), ("Elicitation", nil),
    ]
    /// How long Claude Code lets a waiting hook run, in seconds. A question may sit for hours while the
    /// user is away; when the time is up Claude Code asks in the terminal instead.
    static let answerTimeout = 12 * 60 * 60

    /// Whether a CLI of this version (`2.1.341`, `2.1.341 (Claude Code)`) is given the newer events.
    public static func knowsNewerEvents(cliVersion: String?) -> Bool {
        guard let version = cliVersion?.split(separator: " ").first else { return false }
        let parts = version.split(separator: ".").map { Int($0) ?? 0 }
        return !parts.lexicographicallyPrecedes(newerEventsSince) && parts.count >= 3
    }

    static func manifest(version: String) -> [String: Any] {
        [
            "name": name,
            "version": version,
            "description": "Forwards session events to FingerCode and carries back the user's answers.",
            "author": ["name": "FingerCode"],
        ]
    }

    /// Every hook runs the helper directly (no shell, so paths with spaces are safe). The observing
    /// hooks run in the background, so they cannot delay or block Claude Code. `SessionEnd` is the
    /// exception: Claude Code gives session-end hooks a short shared budget and may not wait for
    /// background ones, and the helper returns in milliseconds.
    ///
    /// The answering hooks (`ask`) are a second group beside the observing one. They wait, because their
    /// output is the answer; when FingerCode has none to give it closes the connection and the helper
    /// prints nothing, which is Claude Code's "no decision, ask the user as usual".
    static func hooksDocument(helper: URL, cliVersion: String? = nil, knownEvents: [String]? = nil) -> [String: Any] {
        var hooks: [String: [[String: Any]]] = [:]
        // What the CLI itself said it knows wins over what its version suggests.
        let newer =
            knownEvents.map { known in newerEvents.filter(known.contains) }
            ?? (knowsNewerEvents(cliVersion: cliVersion) ? newerEvents : [])
        for event in events + newer {
            var handler: [String: Any] = [
                "type": "command", "command": helper.path, "args": [event], "timeout": 5,
            ]
            if event == "SessionEnd" { handler["timeout"] = 1 } else { handler["async"] = true }
            hooks[event] = [["hooks": [handler]]]
        }
        for (event, matcher) in answeredEvents {
            var group: [String: Any] = [
                "hooks": [
                    ["type": "command", "command": helper.path, "args": [event, "ask"], "timeout": answerTimeout]
                ]
            ]
            if let matcher { group["matcher"] = matcher }
            hooks[event, default: []].append(group)
        }
        return ["description": "FingerCode event bridge", "hooks": hooks]
    }

    /// Writes the plugin under `directory` and returns the folder to pass to `--plugin-dir`.
    /// Files are rewritten only when their content changes. `cliVersion`: the user's Claude Code, when
    /// known; it decides whether the newer events are registered, unless `knownEvents` says which of the
    /// events the CLI knows.
    @discardableResult
    public static func install(
        in directory: URL, helper: URL, version: String, cliVersion: String? = nil, knownEvents: [String]? = nil
    ) throws -> URL {
        let root = directory.appendingPathComponent(name, isDirectory: true)
        let files: [(URL, [String: Any])] = [
            (root.appendingPathComponent(".claude-plugin/plugin.json"), manifest(version: version)),
            (
                root.appendingPathComponent("hooks/hooks.json"),
                hooksDocument(helper: helper, cliVersion: cliVersion, knownEvents: knownEvents)
            ),
        ]
        for (file, document) in files {
            let data = try JSONSerialization.data(
                withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            if (try? Data(contentsOf: file)) == data { continue }
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        }
        return root
    }
}
