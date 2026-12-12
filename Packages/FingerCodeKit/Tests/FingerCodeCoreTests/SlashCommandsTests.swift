import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct SlashCommandsTests {
    private func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    @Test func projectAndUserCommandsAndSkillsAreFoundBeforeBuiltInOnes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("slash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("project")
        let user = root.appendingPathComponent("user")
        try write(
            "---\ndescription: \"Ship the release\"\n---\nSteps…",
            to: project.appendingPathComponent(".claude/commands/ship.md"))
        try write("# Fix an issue\nBody", to: project.appendingPathComponent(".claude/commands/gh/fix.md"))
        try write(
            "---\nname: audit\ndescription: Audit the code\n---\n",
            to: project.appendingPathComponent(".claude/skills/audit/SKILL.md"))
        try write("Mine", to: user.appendingPathComponent("commands/ship.md"))
        try write("Review, my way", to: user.appendingPathComponent("commands/review.md"))

        let all = SlashCommands.all(projectRoot: project, claudeDirectory: user)
        #expect(all.prefix(3).map(\.name) == ["audit", "gh:fix", "ship"])
        #expect(all.first { $0.name == "ship" }?.detail == "Ship the release")
        #expect(all.first { $0.name == "gh:fix" }?.detail == "Fix an issue")
        #expect(all.first { $0.name == "review" }?.source == .user)
        #expect(all.filter { $0.name == "review" }.count == 1)
        #expect(all.contains { $0.name == "compact" && $0.source == .builtIn })
        #expect(!all.contains { $0.name == "model" || $0.name == "effort" })
    }

    @Test func commandsTheCLIListsAreOfferedInItsWordsAndTheWithheldOnesStayOut() {
        let listed = [
            (name: "compact", detail: "Free up context by summarizing the conversation so far"),
            (name: "model", detail: "Set the AI model"), (name: "__remote-workflow", detail: "Internal"),
            (name: "recap", detail: ""), (name: "goal", detail: "Set a goal"),
        ]
        let own = SlashCommands.ownCommands(listed: listed)
        #expect(own.first { $0.name == "compact" }?.detail == "Free up context by summarizing the conversation so far")
        // The ones that work only at Claude Code's own prompt are kept though the CLI does not list them.
        #expect(own.contains { $0.name == "rewind" })
        #expect(own.suffix(2).map(\.name) == ["recap", "goal"])
        #expect(own.last { $0.name == "recap" }?.detail == "Command")
        #expect(!own.contains { $0.name == "model" || $0.name.hasPrefix("_") })
        #expect(SlashCommands.ownCommands(listed: []) == SlashCommands.builtIn)
    }

    @Test func matchesPutPrefixesFirst() {
        let commands = ["compact", "context", "cost", "mcp"].map {
            SlashCommand(name: $0, detail: "", source: .builtIn)
        }
        #expect(SlashCommands.matching("co", in: commands).map(\.name) == ["compact", "context", "cost"])
        #expect(SlashCommands.matching("c", in: commands).map(\.name) == ["compact", "context", "cost", "mcp"])
        #expect(SlashCommands.matching("zz", in: commands).isEmpty)
        #expect(SlashCommands.matching("", in: commands, limit: 2).count == 2)
    }
}
