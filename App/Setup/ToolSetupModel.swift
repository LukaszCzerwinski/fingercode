import AppKit
import ClaudeBridge
import FingerCodeCore
import Observation
import TerminalKit

/// Setting up the tools FingerCode drives: what each one still needs, and the terminal a step runs in.
///
/// Nothing is installed or changed on the app's own initiative. A step is a command shown in full; it
/// runs when the user presses its button, as the user, in a terminal they can read and type into.
/// Signing in is the tool's own dialogue there: the app passes nothing in and reads nothing out.
@MainActor
@Observable
final class ToolSetupModel {
    @ObservationIgnored weak var app: AppModel?

    /// The step that was run last, and the terminal it ran or runs in.
    private(set) var shown: SetupStep?
    private(set) var terminal: TerminalSession?
    /// Asking the tools about themselves.
    private(set) var isChecking = false
    /// macOS is installing the Command Line Tools in its own window.
    private(set) var isWaitingForSystemInstaller = false
    @ObservationIgnored private var waiting: Task<Void, Never>?

    var identity = GitIdentity(name: NSFullUserName())
    private(set) var isSavingIdentity = false
    private(set) var identityFailure: String?

    var isRunning: Bool { terminal?.isRunning == true }

    func step(for tool: ToolStatus) -> SetupStep? {
        guard let app, let environment = app.environment else { return nil }
        return ToolSetup.nextStep(
            for: tool, attention: app.toolAttention[tool.kind], on: SetupMachine(environment: environment))
    }

    /// Looks for the tools again and asks the ones found whether they are set up.
    func check() async {
        guard let app, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        // A look that is already under way (the one at launch) is waited for: refreshing during it
        // does nothing, and the tools would be asked before they are known.
        while app.isProbing { try? await Task.sleep(for: .milliseconds(100)) }
        await app.refreshEnvironment()
        await app.checkToolSetup()
    }

    /// Runs a step's command in a new terminal. One at a time.
    func run(_ step: SetupStep) {
        guard let app, let environment = app.environment, !isRunning else { return }
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let terminal = TerminalSession(
            theme: TerminalTheme(variant: isDark ? .dark : .light), font: TerminalFont.standard)
        terminal.onExit = { [weak self, weak terminal] in
            guard let self, let terminal, self.terminal === terminal else { return }
            self.finished(step, succeeded: terminal.state == .exited(code: 0))
        }
        self.terminal = terminal
        shown = step
        terminal.start(
            ProcessLaunch(
                executable: "/bin/bash", arguments: ["-c", step.command],
                environment: ProcessLaunch.terminalEnvironment(base: environment.variables),
                workingDirectory: NSHomeDirectory()))
    }

    private func finished(_ step: SetupStep, succeeded: Bool) {
        Task {
            await check()
            if step.continuesInSystemInstaller, succeeded, app?.tool(step.kind)?.isInstalled != true {
                waitForSystemInstaller(of: step.kind)
            }
        }
    }

    /// The system installer reports to nobody, so the disk is looked at until the tool is there. Only
    /// file checks: the stand-in in /usr/bin is not run, which would open another system window.
    private func waitForSystemInstaller(of kind: ToolStatus.Kind) {
        waiting?.cancel()
        isWaitingForSystemInstaller = true
        waiting = Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(45 * 60)
            while !Task.isCancelled, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .seconds(4))
                if DeveloperTools.provide(kind.rawValue) { break }
            }
            guard !Task.isCancelled else { return }
            self?.isWaitingForSystemInstaller = false
            await self?.check()
        }
    }

    /// Stops the running step. What it had already done stays done.
    func stop() {
        terminal?.terminateNow()
        waiting?.cancel()
        isWaitingForSystemInstaller = false
    }

    /// Puts the finished step's terminal away.
    func dismissTerminal() {
        guard !isRunning else { return }
        terminal = nil
        shown = nil
    }

    /// Records the name and address in the user's own git configuration (`git config --global`).
    func saveIdentity() async {
        guard let app, let git = app.tool(.git)?.path, let environment = app.environment, identity.isUsable,
            !isSavingIdentity
        else { return }
        isSavingIdentity = true
        defer { isSavingIdentity = false }
        identityFailure = nil
        for arguments in identity.commands {
            let result = try? await ProcessRunner.run(git, arguments: arguments, environment: environment.variables)
            guard let result, result.succeeded else {
                let complaint = result?.stderrString.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                identityFailure = complaint.isEmpty ? "git did not accept this." : complaint
                return
            }
        }
        await app.checkToolSetup()
    }
}
