import ClaudeBridge
import FingerCodeCore
import Foundation
import Observation
import TerminalKit

/// The MCP servers Claude Code has for this project, asked from the CLI itself (`claude mcp …`). The
/// commands print and exit: no model is used. FingerCode keeps no list of its own and reads no tokens;
/// adding, removing and signing in are done by the CLI, in the CLI's files.
@MainActor
@Observable
final class MCPModel {
    enum Phase: Equatable {
        case idle, checking
        case failed(String)
    }

    /// True while the MCP Servers sheet is up.
    var isShowing = false
    private(set) var servers: [MCPServer] = []
    /// The servers of the project's `.mcp.json`, which the people working on it share.
    private(set) var projectEntries: [ProjectMCPFile.Entry] = []
    private(set) var phase = Phase.idle
    private(set) var checkedAt: Date?
    /// What the last change (add, remove) said when it failed.
    var changeError: String?
    @ObservationIgnored private var generation = 0

    func isShared(_ server: MCPServer) -> Bool { projectEntries.contains { $0.name == server.name } }

    /// Asks the CLI for the servers and their state. The CLI starts each server briefly to check it.
    func refresh(in project: ProjectModel) async {
        let root = project.root
        projectEntries = ProjectMCPFile.servers(in: root)
        guard let environment = project.app.environment, let executable = project.sessions.claude?.path else {
            phase = .failed("Claude Code was not found on this Mac.")
            return
        }
        generation += 1
        let asked = generation
        phase = .checking
        let result = try? await ProcessRunner.run(
            executable, arguments: MCPServer.listArguments, environment: environment.variables,
            currentDirectory: root, timeout: .seconds(60))
        guard asked == generation else { return }
        guard let result, result.succeeded else {
            let said = result?.stderrString.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            phase = .failed(said.isEmpty ? "Claude Code did not answer `claude mcp list` in a minute." : said)
            return
        }
        servers = MCPServer.parse(list: result.stdoutString)
        checkedAt = Date()
        phase = .idle
    }

    /// Adds a server with `claude mcp add`. Returns true when the CLI accepted it.
    func add(_ draft: MCPServerDraft, in project: ProjectModel) async -> Bool {
        await change(MCPServer.addArguments(draft), in: project)
    }

    func remove(_ server: MCPServer, scope: MCPServer.Scope, in project: ProjectModel) async {
        _ = await change(MCPServer.removeArguments(name: server.name, scope: scope), in: project)
    }

    private func change(_ arguments: [String], in project: ProjectModel) async -> Bool {
        guard let environment = project.app.environment, let executable = project.sessions.claude?.path else {
            changeError = "Claude Code was not found on this Mac."
            return false
        }
        let result = try? await ProcessRunner.run(
            executable, arguments: arguments, environment: environment.variables, currentDirectory: project.root,
            timeout: .seconds(30))
        guard let result, result.succeeded else {
            let said = [result?.stderrString, result?.stdoutString].compactMap { $0 }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            changeError = said ?? "Claude Code did not finish the command."
            return false
        }
        changeError = nil
        await refresh(in: project)
        return true
    }

    /// Signing in to a server is the CLI's own flow (it opens the browser): it runs in a terminal tab.
    func signIn(to server: MCPServer, in project: ProjectModel) {
        guard let environment = project.app.environment, let executable = project.sessions.claude?.path else { return }
        project.sessions.newShell(
            running: ProcessLaunch(
                executable: executable.path, arguments: MCPServer.loginArguments(name: server.name),
                environment: ProcessLaunch.terminalEnvironment(base: environment.variables),
                workingDirectory: project.root.path),
            title: "Sign in: \(server.name)")
    }
}
