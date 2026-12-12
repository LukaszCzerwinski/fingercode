import Foundation

/// What FingerCode relies on in Claude Code, in the words a release note would use for it.
///
/// Reading the CLI tells what it offers (`CLIProbe`), not whether something FingerCode builds on behaves
/// differently: the hooks payload, the background session list, `claude -p`'s output, the terminal
/// dialogs. Those changes reach the user only through the release notes, so a note that names one of
/// these is pointed out (ADR 0009). This is a list of FingerCode's own ways of using Claude Code, which
/// is why it may be kept here; the hook events and the launch options come from where they are defined.
public enum CLITouchpoints {
    /// Each touchpoint with the patterns that name it. The first that matches names the note, so the
    /// narrower come first. Patterns are case-sensitive unless they say `(?i)`.
    static var all: [(name: String, patterns: [String])] {
        let events = (BridgePlugin.events + BridgePlugin.newerEvents).joined(separator: "|")
        let options =
            (CLICompatibility.requiredOptions + CLICompatibility.optionalOptions.map(\.name)
            + ["--no-chrome", "--mcp-config"])
            .map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        return [
            ("background sessions", [#"claude (agents|attach|respawn)\b"#, #"(?i)\bbackground sessions?\b"#]),
            (
                "print mode",
                [
                    #"claude -p\b"#, #"(?<![\w-])--print\b"#, #"--(output|input)-format\b"#, #"stream-json"#,
                    #"--json-schema\b"#, #"(?<![\w-])--safe-mode\b"#,
                ]
            ),
            ("plugin check", [#"plugin validate\b"#]),
            (
                "hooks",
                [
                    "`(\(events))`", #"\b(\#(events)) hooks?\b"#,
                    #"(?i)\b(background|async|command|plugin|session) hooks?\b"#,
                    #"(?i)\bhooks? (receive|get|input|output|payload)"#, #"(?i)\bwhat [^.]{0,40}hooks receive"#,
                ]
            ),
            (
                "dialogs",
                [
                    #"AskUserQuestion|ExitPlanMode|\bElicitation\b"#,
                    #"(?i)\b(trust dialog|folder trust|permission (prompt|dialog)s?)\b"#,
                    #"(?i)\basks? you a question\b"#,
                ]
            ),
            ("session options", ["(?<![\\w-])(\(options))(?![\\w-])"]),
            ("work trees", [#"(?i)\bworktrees?\b|--worktree\b"#]),
            ("session names", [#"(?i)\bsession (titles?|names?)\b|/rename\b"#]),
            ("status line", [#"(?i)\bstatus ?lines?\b"#]),
            ("transcripts", [#"(?i)\btranscripts?\b"#]),
            ("editor connection", [#"`/ide`|\bIDE\b"#]),
            ("MCP servers", [#"claude mcp (add|remove|list|login)\b"#, #"--strict-mcp-config\b"#]),
            ("limits", [#"(?i)\b(rate|usage) limits?\b"#]),
            ("updates", [#"claude update\b|(?i)\bauto-?updates?\b"#]),
        ]
    }

    private static let compiled: [(name: String, expressions: [NSRegularExpression])] = all.map { touchpoint in
        (touchpoint.name, touchpoint.patterns.compactMap { try? NSRegularExpression(pattern: $0) })
    }

    /// The touchpoint a release note names, if any.
    public static func touched(by text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        return compiled.first { touchpoint in
            touchpoint.expressions.contains { $0.firstMatch(in: text, range: range) != nil }
        }?.name
    }
}
