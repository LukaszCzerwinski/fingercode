import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

@main
struct FingerCodeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel.shared
    @AppStorage(Shortcuts.storageKey) private var shortcuts = ""

    init() {
        // One window is one project; system window tabs would blur that.
        NSWindow.allowsAutomaticWindowTabbing = false
        // The start screen by default; the project windows of last time only when the user asks for them
        // in Settings › General, whatever the system's "Close windows when quitting" says.
        StartupChoice.stored.apply()
    }

    var body: some Scene {
        Window(AppInfo.name, id: WindowID.welcome) {
            WelcomeView()
                .opensRequestedProjects()
                .environment(model)
                .tint(Palette.accent)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .commands {
            AppCommands(model: model)
            AppearanceCommands()
            ProjectCommands()
            SessionCommands()
        }

        // Keyed by canonical path (a String): the same folder always maps to the same window,
        // including after state restoration, which URL equality did not guarantee.
        WindowGroup(id: WindowID.project, for: String.self) { $path in
            if let path {
                ProjectWindow(root: URL(fileURLWithPath: path, isDirectory: true))
                    .opensRequestedProjects()
                    .environment(model)
                    .tint(Palette.accent)
            }
        }
        .defaultSize(width: 1180, height: 760)

        Window("Agents", id: WindowID.agents) {
            AgentsWindow()
                .environment(model)
                .tint(Palette.accent)
        }
        .defaultSize(width: 760, height: 560)
        .keyboardShortcut(Shortcuts.shortcut("agentsWindow", shortcuts))

        Window("New Project", id: WindowID.newProject) {
            NewProjectView()
                .environment(model)
                .tint(Palette.accent)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)

        Window("What's New in Claude Code", id: WindowID.claudeCodeNews) {
            ClaudeCodeNewsView()
                .environment(model)
                .tint(Palette.accent)
        }
        .defaultSize(width: 700, height: 680)
        .restorationBehavior(.disabled)

        Window("Set Up Tools", id: WindowID.toolSetup) {
            ToolSetupView()
                .environment(model)
                .tint(Palette.accent)
        }
        .defaultSize(width: 700, height: 660)
        .restorationBehavior(.disabled)

        Window("Acknowledgements", id: WindowID.acknowledgements) {
            AcknowledgementsView().tint(Palette.accent)
        }
        .defaultSize(width: 820, height: 560)

        Settings {
            SettingsView()
                .environment(model)
                .tint(Palette.accent)
        }
        .windowResizability(.contentMinSize)
    }
}

enum WindowID {
    static let welcome = "welcome"
    static let project = "project"
    static let agents = "agents"
    static let acknowledgements = "acknowledgements"
    static let claudeCodeNews = "claudeCodeNews"
    static let newProject = "newProject"
    static let toolSetup = "toolSetup"
}

/// Light, dark, or whatever the system uses.
enum AppearanceChoice: String, CaseIterable {
    case system, light, dark

    static let storageKey = "appearance"

    var title: String {
        switch self {
        case .system: "Match System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    @MainActor static var stored: AppearanceChoice {
        UserDefaults.standard.string(forKey: storageKey).flatMap(AppearanceChoice.init) ?? .system
    }
}

struct AppearanceCommands: Commands {
    @AppStorage(AppearanceChoice.storageKey) private var appearance = AppearanceChoice.system

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppearanceChoice.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .onChange(of: appearance) { _, choice in choice.apply() }
        }
    }
}

struct AppCommands: Commands {
    @AppStorage(Shortcuts.storageKey) private var shortcuts = ""
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    @AppStorage(TourPane.seenKey) private var hasSeenTour = false

    var body: some Commands {
        CommandGroup(after: .help) {
            Button("Show the Tour") {
                hasSeenTour = false
                openWindow(id: WindowID.welcome)
            }
            Button("Set Up Tools…") { openWindow(id: WindowID.toolSetup) }
            Button("What's New in Claude Code") { openWindow(id: WindowID.claudeCodeNews) }
            Button("Acknowledgements") { openWindow(id: WindowID.acknowledgements) }
        }
        CommandGroup(replacing: .appInfo) {
            Button("About \(AppInfo.name)") {
                NSApplication.shared.orderFrontStandardAboutPanel(options: [
                    .credits: NSAttributedString(
                        string: "\(AppInfo.name) by \(AppInfo.brand)",
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 11),
                            .foregroundColor: NSColor.secondaryLabelColor,
                        ])
                ])
            }
            CheckForUpdatesButton()
        }
        CommandGroup(replacing: .newItem) {
            Button("New Project…") {
                model.newProjectCompanion = nil
                openWindow(id: WindowID.newProject)
            }
            .keyboardShortcut(Shortcuts.shortcut("newProject", shortcuts))
            Button("Open Folder…") {
                if let url = model.chooseFolder() { model.openInWorkspaceWindows([url], using: openWindow) }
            }
            .keyboardShortcut(Shortcuts.shortcut("openFolder", shortcuts))
            Button("Welcome to \(AppInfo.name)") { openWindow(id: WindowID.welcome) }
                .keyboardShortcut(Shortcuts.shortcut("welcome", shortcuts))
        }
    }
}

/// Receives folders opened from outside the app: `open -a FingerCode <folder>`,
/// a folder dropped on the Dock icon, or a path passed on the command line.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppearanceChoice.stored.apply()
        TitleBarZoom.install()
        AppUpdater.shared.start()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // `fingercode://turn?…` links point at a turn of a conversation; everything else is a folder.
        let references = urls.compactMap(TurnReference.init(url:))
        if let reference = references.first { AppModel.shared.open(reference) }
        AppModel.shared.requestOpen(urls.filter(\.isFileURL))
    }

    func applicationWillTerminate(_ notification: Notification) {
        for project in AppModel.shared.openProjects {
            project.persistWorkspace()
            project.sessions.terminateAll()
            project.languages.shutdown()
        }
        AppModel.shared.toolSetup.stop()
        AppModel.shared.stopBridge()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        for project in AppModel.shared.openProjects { project.sessions.markVisibleRead() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Quitting stops every session: not while Claude is working in any window, unless the user says so.
        let busy = RunningWorkPrompt.busySessions(in: AppModel.shared.openProjects)
        guard RunningWorkPrompt.confirm(stopping: busy, by: "Quit") else { return .terminateCancel }
        let projects = AppModel.shared.projectsWithUnsavedChanges
        guard !projects.isEmpty else { return .terminateNow }
        switch UnsavedChangesPrompt.ask(about: projects.flatMap(\.unsavedDocumentNames), closing: "quitting") {
        case .discard: return .terminateNow
        case .cancel: return .terminateCancel
        case .save:
            Task { @MainActor in
                var allSaved = true
                for project in projects where !(await project.saveAllAndWait()) { allSaved = false }
                sender.reply(toApplicationShouldTerminate: allSaved)
            }
            return .terminateLater
        }
    }
}

/// Any live window can fulfil open requests, because only views can reach `openWindow`.
private struct OpenRequestHandler: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    func body(content: Content) -> some View {
        content.onChange(of: model.openRequests, initial: true) {
            let urls = model.takeOpenRequests()
            guard !urls.isEmpty else { return }
            // A folder of a workspace opens in the workspace's window.
            model.openInWorkspaceWindows(urls, using: openWindow)
            dismissWindow(id: WindowID.welcome)
        }
    }
}

extension View {
    func opensRequestedProjects() -> some View { modifier(OpenRequestHandler()) }
}
