import AppKit
import ClaudeBridge
import Foundation

/// What a session was asked to run with. Nil means Claude Code's own default.
struct SessionChoices: Equatable {
    var model: String?
    var effort: ClaudeLaunch.Effort?
    var permissionMode: ClaudeLaunch.PermissionMode?

    init(model: String? = nil, effort: ClaudeLaunch.Effort? = nil, permissionMode: ClaudeLaunch.PermissionMode? = nil) {
        self.model = model
        self.effort = effort
        self.permissionMode = permissionMode
    }

    init(_ options: ClaudeLaunch.Options) {
        self.init(model: options.model, effort: options.effort, permissionMode: options.permissionMode)
    }
}

extension SessionTab {
    /// The model in use: what the session reports, else what was asked for.
    var modelLabel: String? { statusReport?.modelName ?? choices.model }

    var effort: ClaudeLaunch.Effort? {
        statusReport?.effort.flatMap(ClaudeLaunch.Effort.init) ?? choices.effort
    }

    var permissionMode: ClaudeLaunch.PermissionMode? {
        activity.permissionMode.flatMap(ClaudeLaunch.PermissionMode.init(reported:)) ?? choices.permissionMode
    }

    /// Whether the session sits at its prompt, so a command typed for it is taken as a command.
    var isAtPrompt: Bool {
        guard isRunning else { return false }
        switch activity.status {
        case .working, .needsInput, .ended: return false
        default: return true
        }
    }

    /// The flags that restore this session's choices when its process starts again.
    var launchOptions: ClaudeLaunch.Options {
        ClaudeLaunch.Options(
            model: choices.model, permissionMode: choices.permissionMode, effort: choices.effort, name: customName)
    }
}

extension SessionsModel {
    /// Names a session. The name is kept with the project; a session at its prompt is also told with
    /// `/rename`, so Claude Code lists it under the same name. Otherwise it learns the name when it next starts.
    func rename(_ tab: SessionTab, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != (tab.customName ?? "") else { return }
        tab.customName = name.isEmpty ? nil : name
        if !name.isEmpty, tab.isAtPrompt { tab.terminal?.submit("/rename \(name)") }
    }

    // Model, effort and permission mode are launch flags of one process. Claude Code's `/model` and
    // `/effort` would also work in a running session, but they save the choice as the user's default for
    // every later session (seen with 2.1.340), and FingerCode does not change the user's Claude Code
    // settings. So a running session is ended at its prompt and started again on the same conversation.

    func setModel(_ model: String?, for tab: SessionTab) {
        guard tab.choices.model != model else { return }
        tab.choices.model = model
        restartAtPrompt(tab)
    }

    func setEffort(_ effort: ClaudeLaunch.Effort?, for tab: SessionTab) {
        guard tab.choices.effort != effort else { return }
        tab.choices.effort = effort
        restartAtPrompt(tab)
    }

    func setPermissionMode(_ mode: ClaudeLaunch.PermissionMode?, for tab: SessionTab) {
        guard tab.choices.permissionMode != mode else { return }
        tab.choices.permissionMode = mode
        restartAtPrompt(tab)
    }

    /// Records which Claude Code the tab's process is about to run, and returns what is known of it.
    func noteVersion(of executable: URL, for tab: SessionTab) -> CLICapabilities? {
        tab.cliVersion = claude?.version.flatMap(CLIVersion.init)
        return app.claudeCode.capabilities(of: executable)
    }

    /// The running sessions that were started with an older Claude Code than the installed one.
    var sessionsOnOlderVersion: [SessionTab] {
        guard let installed = app.claudeCode.version else { return [] }
        return claudeTabs.filter { tab in tab.isRunning && (tab.cliVersion.map { $0 < installed } ?? false) }
    }

    /// Starts those of them that sit at their prompt again, on the same conversation, so that they run
    /// the installed version. The ones at work are left alone.
    func restartSessionsOnOlderVersion() {
        for tab in sessionsOnOlderVersion { restartAtPrompt(tab) }
    }

    /// Starts a running session again with its current choices. A session that is not running keeps them
    /// for when it starts; one that is busy is left alone (the menus are disabled then).
    private func restartAtPrompt(_ tab: SessionTab) {
        guard tab.isAtPrompt, let terminal = tab.terminal else { return }
        Task {
            await terminal.close()
            resume(tab)
        }
    }
}
