import FingerCodeCore
import Foundation
import TerminalKit

extension SessionsModel {
    /// The terminal tab a script runs in, while it is open.
    func scriptTab(_ script: PackageScripts.Script, of scripts: PackageScripts) -> SessionTab? {
        let key = scripts.key(for: script)
        return shellTabs.first { $0.script == key }
    }

    /// Runs a script in a terminal tab of its own, in its package's folder, through the user's shell so
    /// their PATH and version managers apply. A script that is already running is started again: its old
    /// process is ended first.
    func run(_ script: PackageScripts.Script, of scripts: PackageScripts) {
        guard let environment = app.environment else { return }
        if let old = scriptTab(script, of: scripts) { close(old) }
        let variables = ProcessLaunch.terminalEnvironment(base: environment.variables)
        let shell = variables["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let command = scripts.command(for: script)
        // Outside the project's own package the tab says whose script it is.
        let isOwn = scripts.folder.standardizedFileURL.path == root.standardizedFileURL.path
        let place = isOwn ? "" : "  ·  \(scripts.folder.lastPathComponent)"
        newShell(
            running: ProcessLaunch(
                executable: shell, arguments: ["-l", "-c", command], environment: variables,
                workingDirectory: scripts.folder.path),
            title: "\(scripts.manager.rawValue) run \(script.name)\(place)")
        shellTabs.last?.script = scripts.key(for: script)
    }

    /// Ends a running script; its tab stays, with what it printed.
    func stop(_ script: PackageScripts.Script, of scripts: PackageScripts) {
        guard let terminal = scriptTab(script, of: scripts)?.terminal, terminal.isRunning else { return }
        Task { await terminal.close() }
    }

    /// Brings the script's terminal tab to the front.
    func show(_ script: PackageScripts.Script, of scripts: PackageScripts) {
        guard let tab = scriptTab(script, of: scripts) else { return }
        panels.terminalVisible = true
        select(tab)
    }
}
