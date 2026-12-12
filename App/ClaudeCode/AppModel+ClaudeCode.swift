import AppKit
import ClaudeBridge
import Foundation

extension AppModel {
    /// Claude Code updates itself in the background, while sessions run. Looked at whenever the app
    /// comes to the front and every ten minutes: two file lookups, and a reading only when they differ.
    func watchClaudeCode() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.noticeClaudeCodeChange() }
        }
        // `-claudeCodeCheckSeconds 15` on the command line shortens the wait, to try this by hand.
        let asked = UserDefaults.standard.double(forKey: "claudeCodeCheckSeconds")
        let interval = asked >= 5 ? asked : 600
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                await self?.noticeClaudeCodeChange()
            }
        }
    }

    func noticeClaudeCodeChange() async {
        if claudeCode.executableChanged() {
            // The version shown beside the tool is read again with it.
            await refreshEnvironment()
        } else {
            await readClaudeCode()
        }
    }

    /// Reads what the installed Claude Code offers, if it changed or the reading is old; `force` reads anyway.
    func readClaudeCode(force: Bool = false) async {
        guard let environment else { return }
        await claudeCode.refresh(
            executable: tool(.claude)?.path, environment: environment.variables, claudeDirectory: claudeDirectory,
            force: force)
    }

    /// The hook events the installed Claude Code said it knows, when that reading is of the executable
    /// in use now; nil leaves it to the version.
    var knownHookEvents: [String]? {
        guard let capabilities = claudeCode.capabilities, let version = tool(.claude)?.version,
            capabilities.version == CLIVersion(version)
        else { return nil }
        return capabilities.hookEvents
    }
}
