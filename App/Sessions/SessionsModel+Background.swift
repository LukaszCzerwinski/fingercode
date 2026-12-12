import ClaudeBridge
import FingerCodeCore
import Foundation
import TerminalKit

extension SessionsModel {
    /// Sessions Claude Code is running in the background under this project (`claude --bg`), asked from
    /// the CLI itself. Asking starts `claude agents --json`, which prints and exits: no model is used.
    /// Nil when the CLI could not be asked or does not know the command.
    func backgroundSessions() async -> [CLISession]? {
        guard let environment = app.environment, let executable = claude?.path else { return nil }
        let result = try? await ProcessRunner.run(
            executable, arguments: CLISession.listArguments(under: root), environment: environment.variables,
            currentDirectory: root, timeout: .seconds(10))
        guard let result, result.succeeded else { return nil }
        return CLISession.parse(result.stdout)?.filter(\.isBackground)
    }

    /// Opens a background session in a terminal tab with `claude attach`. The session keeps running when
    /// the tab is closed.
    func attach(to session: CLISession) {
        guard let environment = app.environment, let executable = claude?.path else { return }
        newShell(
            running: ProcessLaunch(
                executable: executable.path, arguments: CLISession.attachArguments(for: session),
                environment: ProcessLaunch.terminalEnvironment(base: environment.variables),
                workingDirectory: root.path),
            title: session.title)
    }
}
