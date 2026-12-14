import ClaudeBridge
import FingerCodeCore
import Foundation

/// Names and defaults of the settings kept in user defaults. Views bind to them with `@AppStorage`.
enum Preferences {
    static let editorFontSizeKey = "editorFontSize"
    static let editorLigaturesKey = "editorLigatures"
    static let terminalFontSizeKey = "terminalFontSize"
    static let sessionModelKey = "defaultSessionModel"
    static let sessionPermissionModeKey = "defaultSessionPermissionMode"
    static let sessionEffortKey = "defaultSessionEffort"
    static let languageServersKey = "useLanguageServers"
    static let completeWhileTypingKey = "completeWhileTyping"
    static let rendererKey = "claudeRenderer"
    static let editorLinkKey = "linkSessionsToEditor"
    static let claudeExecutableKey = "claudeExecutablePath"
    static let workspaceContextKey = "shareWorkspaceWithSessions"
    static let promptQueueKey = "queuePromptsWhileWorking"

    static let defaultEditorFontSize = 14.0
    static let defaultTerminalFontSize = 13.0
    static let fontSizes = 10.0...24.0

    /// Whether new sessions are connected to the editor through Claude Code's IDE protocol.
    static var linksSessionsToEditor: Bool {
        UserDefaults.standard.object(forKey: editorLinkKey) as? Bool ?? true
    }

    /// Whether sessions in a workspace load every folder's CLAUDE.md and are told what the workspace is.
    static var sharesWorkspaceWithSessions: Bool {
        UserDefaults.standard.object(forKey: workspaceContextKey) as? Bool ?? true
    }

    /// Whether a prompt sent while the session works waits here for the step to end.
    static var queuesPrompts: Bool {
        UserDefaults.standard.object(forKey: promptQueueKey) as? Bool ?? true
    }

    /// The share of a session's context window, in percent, above which FingerCode compacts the
    /// conversation between steps; 0 leaves compaction to Claude Code.
    static let autoCompactKey = "autoCompactPercent"

    static var autoCompactThreshold: Double? {
        let percent = UserDefaults.standard.double(forKey: autoCompactKey)
        guard percent > 0 else { return nil }
        return min(max(percent / 100, AutoCompact.range.lowerBound), AutoCompact.range.upperBound)
    }

    /// Whether installed language servers are started for open files.
    static var usesLanguageServers: Bool {
        UserDefaults.standard.object(forKey: languageServersKey) as? Bool ?? true
    }

    /// Whether completions are offered while typing, without Ctrl-Space.
    static var completesWhileTyping: Bool {
        UserDefaults.standard.object(forKey: completeWhileTypingKey) as? Bool ?? true
    }

    static var renderer: ClaudeRenderer {
        UserDefaults.standard.string(forKey: rendererKey).flatMap(ClaudeRenderer.init) ?? .classic
    }

    static var terminalFontSize: Double {
        let stored = UserDefaults.standard.double(forKey: terminalFontSizeKey)
        return stored == 0 ? defaultTerminalFontSize : min(max(stored, fontSizes.lowerBound), fontSizes.upperBound)
    }

    /// Fills in the model, effort and permission mode where a launch did not ask for its own: what the
    /// project sets first, then what is chosen in Settings. They travel as command-line flags of that one
    /// process; Claude Code's own settings are not touched.
    static func applyingSessionDefaults(
        to options: ClaudeLaunch.Options, project: ProjectSettings = ProjectSettings()
    ) -> ClaudeLaunch.Options {
        var options = options
        let defaults = UserDefaults.standard
        func chosen(_ own: String?, _ key: String) -> String? {
            let value = (own ?? defaults.string(forKey: key) ?? "").trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        if options.model == nil { options.model = chosen(project.sessionModel, sessionModelKey) }
        if options.permissionMode == nil {
            options.permissionMode = chosen(project.sessionPermissionMode, sessionPermissionModeKey)
                .flatMap { ClaudeLaunch.PermissionMode(rawValue: $0) }
        }
        if options.effort == nil {
            options.effort = chosen(project.sessionEffort, sessionEffortKey).flatMap(ClaudeLaunch.Effort.init)
        }
        if options.chrome == nil { options.chrome = project.sessionChrome }
        return options
    }
}

/// What FingerCode shows when it starts: the start screen, or the project windows open at the last quit.
enum StartupChoice: String, CaseIterable {
    case startScreen, lastProjects

    static let storageKey = "startupChoice"

    var title: String {
        switch self {
        case .startScreen: "Start screen"
        case .lastProjects: "Last projects"
        }
    }

    static var stored: StartupChoice {
        UserDefaults.standard.string(forKey: storageKey).flatMap(StartupChoice.init) ?? .startScreen
    }

    /// AppKit keeps windows for the next launch when `NSQuitAlwaysKeepsWindows` is on, and reads it when
    /// the app quits. Written into the app's own defaults, it outranks the system-wide "Close windows when
    /// quitting an application", so the choice made here holds either way.
    func apply() {
        UserDefaults.standard.set(self == .lastProjects, forKey: "NSQuitAlwaysKeepsWindows")
    }
}
