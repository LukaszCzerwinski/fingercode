import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

struct GeneralSettings: View {
    @AppStorage(AppearanceChoice.storageKey) private var appearance = AppearanceChoice.system
    @AppStorage(SessionNotifier.settingKey) private var notifyAboutSessions = true
    @AppStorage(StartupChoice.storageKey) private var startup = StartupChoice.startScreen

    var body: some View {
        SettingsSection(title: "Startup") {
            SettingsRow(
                title: "When FingerCode opens",
                detail: "The start screen lists recent projects and workspaces. Last projects reopens the "
                    + "windows that were open when you quit."
            ) {
                Picker("When FingerCode opens", selection: $startup) {
                    ForEach(StartupChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .onChange(of: startup) { _, choice in choice.apply() }
            }
        }
        SettingsSection(title: "Look") {
            SettingsRow(title: "Appearance", detail: "Follow macOS, or stay light or dark.") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppearanceChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .onChange(of: appearance) { _, choice in choice.apply() }
            }
        }
        SettingsSection(title: "Notifications") {
            SettingsRow(
                title: "Notify when a session needs me",
                detail: "Sent when a session waits for permission or finishes while you are elsewhere."
            ) {
                Toggle("Notify when a session needs me", isOn: $notifyAboutSessions).toggleStyle(.switch)
            }
        }
        UpdateSettings()
    }
}

struct EditorSettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage(Preferences.editorFontSizeKey) private var editorFontSize = Preferences.defaultEditorFontSize
    @AppStorage(Preferences.terminalFontSizeKey) private var terminalFontSize = Preferences.defaultTerminalFontSize
    @AppStorage(Preferences.languageServersKey) private var usesLanguageServers = true
    @AppStorage(Preferences.completeWhileTypingKey) private var completesWhileTyping = true
    @AppStorage(Preferences.editorLigaturesKey) private var editorLigatures = false

    var body: some View {
        SettingsSection(title: "Type") {
            SettingsRow(title: "Editor font size", detail: "JetBrains Mono, bundled. Applies to open editors at once.")
            {
                FontSizeControl(
                    title: "Editor font size", value: $editorFontSize, standard: Preferences.defaultEditorFontSize)
            }
            SettingsRow(
                title: "Ligatures in the editor",
                detail: "Draws pairs such as -> and != as one shape. Columns stay put."
            ) {
                Toggle("Ligatures in the editor", isOn: $editorLigatures).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(title: "Terminal font size", detail: "Sessions and shell terminals.") {
                FontSizeControl(
                    title: "Terminal font size", value: $terminalFontSize, standard: Preferences.defaultTerminalFontSize
                )
                .onChange(of: terminalFontSize) {
                    for project in app.openProjects { project.sessions.appearanceChanged() }
                }
            }
        }
        SettingsSection(title: "Language servers") {
            SettingsRow(
                title: "Show problems from installed language servers",
                detail: "Starts the servers found on your PATH for the files you open: sourcekit-lsp, "
                    + "typescript-language-server, pyright, rust-analyzer, gopls, clangd. Installs none."
            ) {
                Toggle("Show problems from installed language servers", isOn: $usesLanguageServers)
                    .toggleStyle(.switch)
            }
            SettingsRow(
                title: "Complete while typing",
                detail: "Offers the language server's completions after two letters or a dot. "
                    + "Off, they come only when asked for with Ctrl-Space."
            ) {
                Toggle("Complete while typing", isOn: $completesWhileTyping)
                    .toggleStyle(.switch)
            }
        }
    }
}

/// A size in points with a stepper, and a way back to the standard size.
private struct FontSizeControl: View {
    let title: String
    @Binding var value: Double
    let standard: Double

    var body: some View {
        HStack(spacing: Space.s) {
            if value != standard {
                Button("Reset") { value = standard }
                    .buttonStyle(.link)
                    .accessibilityLabel("Reset \(title)")
            }
            Text("\(Int(value)) pt")
                .font(.fcCode)
                .foregroundStyle(Palette.ink)
                .frame(width: 44, alignment: .trailing)
            Stepper(title, value: $value, in: Preferences.fontSizes, step: 1)
        }
    }
}

struct SessionSettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage(Preferences.sessionModelKey) private var model = ""
    @AppStorage(Preferences.sessionPermissionModeKey) private var permissionMode = ""
    @AppStorage(Preferences.sessionEffortKey) private var effort = ""
    @AppStorage(Preferences.rendererKey) private var renderer = ClaudeRenderer.classic.rawValue
    @AppStorage(Preferences.claudeExecutableKey) private var executable = ""
    @AppStorage(Preferences.resumesSessionsKey) private var resumes = true
    @AppStorage(Preferences.promptSuggestionsKey) private var suggestions = true
    @AppStorage(AgentViewMode.settingKey) private var showsSteps = AgentViewMode.startsWithSteps
    @AppStorage(Preferences.answersInAppKey) private var answersHere = true
    @AppStorage(Preferences.workspaceContextKey) private var workspaceContext = true
    @AppStorage(Preferences.promptQueueKey) private var queuesPrompts = true

    var body: some View {
        SettingsSection(title: "In the window") {
            SettingsRow(
                title: "Continue sessions from last time",
                detail: "A session kept from the last time picks up its conversation when you show it. "
                    + "Off: it waits for Resume."
            ) {
                Toggle("Continue sessions from last time", isOn: $resumes).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(
                title: "Show sessions as steps",
                detail: "A session opens as its steps, with the prompt line under them. Off: as its terminal. "
                    + "⇧⌘T switches, and the switch is remembered."
            ) {
                Toggle("Show sessions as steps", isOn: $showsSteps).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(
                title: "Suggest the next prompt",
                detail: "After a turn, Claude Code's own suggestion appears in the empty prompt line; Tab takes it. "
                    + "It is read from the session's terminal, so it follows Claude Code's setting for suggestions."
            ) {
                Toggle("Suggest the next prompt", isOn: $suggestions).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(
                title: "Queue prompts while a session works",
                detail: "A prompt sent while the session works waits above the prompt line and goes out when "
                    + "the step ends; until then it can be changed, moved or dropped. Off: it goes straight "
                    + "to Claude Code, which takes it into the running step."
            ) {
                Toggle("Queue prompts while a session works", isOn: $queuesPrompts).labelsHidden()
                    .toggleStyle(.switch)
            }
            SettingsRow(
                title: "Answer questions here",
                detail: "Questions, plans and permission requests appear as cards above the prompt. "
                    + "Off: they stay in the terminal. Applies to sessions started from now on."
            ) {
                Toggle("Answer questions here", isOn: $answersHere).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(
                title: "Share the workspace with sessions",
                detail: "A session in a workspace reads every project's CLAUDE.md, not only its own folder's, "
                    + "and is told which projects make up the workspace. Applies to sessions started from now on."
            ) {
                Toggle("Share the workspace with sessions", isOn: $workspaceContext).labelsHidden()
                    .toggleStyle(.switch)
            }
        }
        SettingsSection(title: "New sessions") {
            SettingsRow(
                title: "Model", detail: "An alias such as sonnet, or a full model name. Empty: Claude Code's default."
            ) {
                TextField("Model", text: $model, prompt: Text("Default"))
                    .textFieldStyle(.roundedBorder)
                    .font(.fcCode)
                    .frame(width: 200, alignment: .trailing)
            }
            SettingsRow(title: "Effort", detail: "How much the model thinks before it answers.") {
                Picker("Effort", selection: $effort) {
                    Text("Claude Code's default").tag("")
                    ForEach(offered(app.claudeCode.efforts.map(\.rawValue), and: effort), id: \.self) {
                        Text(ClaudeLaunch.Effort(rawValue: $0)?.title ?? $0).tag($0)
                    }
                }
                .frame(width: 200, alignment: .trailing)
            }
            SettingsRow(title: "Permission mode", detail: "What a session may do without asking.") {
                Picker("Permission mode", selection: $permissionMode) {
                    Text("Claude Code's default").tag("")
                    ForEach(offered(app.claudeCode.permissionModes.map(\.rawValue), and: permissionMode), id: \.self) {
                        Text(ClaudeLaunch.PermissionMode(rawValue: $0)?.title ?? $0).tag($0)
                    }
                }
                .frame(width: 200, alignment: .trailing)
            }
            SettingsRow(
                title: "Terminal interface",
                detail: "Classic keeps the conversation in the terminal's scrollback, so search and copy work. "
                    + "Full screen adds mouse support. Applies to sessions started from now on."
            ) {
                Picker("Terminal interface", selection: $renderer) {
                    Text("Classic").tag(ClaudeRenderer.classic.rawValue)
                    Text("Full screen").tag(ClaudeRenderer.fullscreen.rawValue)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
        }
        SettingsSection(title: "Found on this Mac") {
            ForEach(app.tools) { tool in
                SettingsRow(title: tool.kind.displayName, detail: tool.path?.path.abbreviatingHome) {
                    SettingsValue(
                        text: tool.version ?? (tool.isInstalled ? "version unknown" : "not found"),
                        isDimmed: !tool.isInstalled)
                }
            }
            SettingsRow(
                title: "Set up",
                detail: "Install a tool that is missing, sign in, or give Git the name it commits with. "
                    + "Each step shows its command before it runs."
            ) {
                ToolSetupButton(title: "Set Up Tools…")
            }
            SettingsRow(
                title: "Claude Code executable",
                detail: "Leave empty to use the one on your PATH. Signing in and your plan belong to Claude Code."
            ) {
                HStack(spacing: Space.s) {
                    TextField("Claude Code executable", text: $executable, prompt: Text("Found on PATH"))
                        .textFieldStyle(.roundedBorder)
                        .font(.fcCode)
                        .frame(width: 200, alignment: .trailing)
                        .onSubmit { Task { await app.refreshEnvironment() } }
                    Button("Look Again") { Task { await app.refreshEnvironment() } }
                }
            }
        }
    }
}

/// The values a picker offers: what the installed Claude Code lists, and the one that is set even when
/// this version no longer lists it, so that it stays visible instead of showing as nothing.
func offered(_ listed: [String], and chosen: String) -> [String] {
    chosen.isEmpty || listed.contains(chosen) ? listed : listed + [chosen]
}

struct IntegrationSettings: View {
    @AppStorage(Preferences.editorLinkKey) private var linksEditor = true
    @AppStorage(AppModel.bridgeSettingKey) private var useSessionBridge = true
    @AppStorage(UsageModel.relaySettingKey) private var relaysStatusLine = true

    var body: some View {
        SettingsSection(title: "Claude Code") {
            SettingsRow(
                title: "Connect new sessions to the editor",
                detail: "A session shows its changes here for you to accept before they are written, and knows "
                    + "which file and lines you have selected."
            ) {
                Toggle("Connect new sessions to the editor", isOn: $linksEditor).toggleStyle(.switch)
            }
            SettingsRow(
                title: "Load FingerCode's plugin in new sessions",
                detail: "Reports what a session is doing: working, waiting for you, done. Without it, status comes "
                    + "from the terminal alone."
            ) {
                Toggle("Load FingerCode's plugin in new sessions", isOn: $useSessionBridge).toggleStyle(.switch)
            }
            SettingsRow(
                title: "Read context and limits from the status line",
                detail: "Shows how full a session's context window is, and your 5-hour and 7-day limits."
            ) {
                Toggle("Read context and limits from the status line", isOn: $relaysStatusLine).toggleStyle(.switch)
            }
        }
    }
}

struct PrivacySettings: View {
    private var updatesValue: String {
        guard AppUpdater.shared.isAvailable else { return "Not in this build" }
        return AppUpdater.shared.checksAutomatically ? "Daily" : "Only when you ask"
    }

    var body: some View {
        SettingsSection(title: "What FingerCode does with your data") {
            SettingsRow(
                title: "Telemetry",
                detail: "\(AppInfo.name) sends nothing about you, your projects or your sessions anywhere."
            ) {
                SettingsValue(text: "None")
            }
            SettingsRow(
                title: "Updates of \(AppInfo.name)",
                detail: "The one request \(AppInfo.name) makes itself: the list of versions from fingercode.dev, "
                    + "once a day if you allow it, and a new version from GitHub when you install one. It "
                    + "carries the version you have and nothing else. Change it in General."
            ) {
                SettingsValue(text: updatesValue)
            }
            SettingsRow(
                title: "Account and sign-in",
                detail: "Your credentials are never read, stored or forwarded."
            ) {
                SettingsValue(text: "Handled by Claude Code")
            }
            SettingsRow(
                title: "Summaries of Claude Code updates",
                detail: "Written by your own Claude Code, on your account, and only when you ask for one or "
                    + "choose to have them. Release notes come from Claude Code's copy on this Mac."
            ) {
                SettingsValue(text: ClaudeCodeModel.consent.title)
            }
            SettingsRow(
                title: "Transcripts",
                detail: "Read on this Mac to show sessions and their steps. They are never changed or copied."
            ) {
                SettingsValue(text: "Read-only")
            }
        }
    }
}
