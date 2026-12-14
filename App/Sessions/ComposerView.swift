import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// A native field for writing a prompt, under the conversation of a running session. Sending pastes
/// the text into the session's terminal and presses Return: Claude Code's own input stays in charge.
struct ComposerView: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    let tab: SessionTab
    /// The height of the session's column: how much of it the prompt may take.
    var room: CGFloat = 600
    @State private var isFocused = false
    /// The height the whole prompt needs, as the field measures it.
    @State private var promptHeight: CGFloat = PromptStyle.lineHeight + 10
    /// More room for a long prompt, asked for with the button beside the field.
    @State private var isExpanded = false
    /// Files matching the `@mention` being typed, or turns matching the `#reference`.
    @State private var suggestions: [ComposerSuggestion] = []
    @State private var highlighted = 0
    /// The draft for which the suggestions were dismissed with Esc.
    @State private var dismissedDraft: String?

    private var showsSuggestions: Bool { !suggestions.isEmpty && dismissedDraft != tab.composer.draft }

    private var isWaitingForDecision: Bool {
        if case .needsInput = tab.activity.status { return true }
        return false
    }

    /// One line of prompt with the field's own margins.
    static let lineRoom = PromptStyle.lineHeight + 10

    /// The folder the session's `@path` mentions count from: the folder of the workspace it was started
    /// in, else the project. A session in a work tree reads the same relative path in its own copy.
    private var sessionFolder: URL { tab.workspaceFolder ?? project.root }

    /// How tall the field grows by itself before it scrolls: about a third of the session's column.
    private var growLimit: CGFloat { max(110, min(230, room * 0.34)) }
    /// The room a long prompt gets when asked for.
    private var expandedHeight: CGFloat { max(growLimit, room * 0.62) }
    private var fieldHeight: CGFloat {
        isExpanded ? expandedHeight : min(max(promptHeight, Self.lineRoom), growLimit)
    }

    var body: some View {
        let composer = tab.composer
        VStack(spacing: 0) {
            Rectangle().fill(Palette.line).frame(height: 1)
            // A question FingerCode can answer has its card above; this is for one only the terminal shows.
            TerminalWaitingStrip(tab: tab)
            if showsSuggestions { suggestionList }
            // A prompt line, not a chat box: the next step is typed where the steps end.
            HStack(alignment: .bottom, spacing: Space.s) {
                // The mark stays with the first line however long the prompt gets.
                Text("›")
                    .font(.code(size: 15).weight(.bold))
                    .foregroundStyle(isFocused ? Palette.accent : Palette.inkTertiary)
                    .frame(width: 22, height: Self.lineRoom)
                    .frame(height: fieldHeight, alignment: .top)
                    .accessibilityHidden(true)
                field(composer)
                VStack(spacing: 4) {
                    if isExpanded || promptHeight > growLimit { expandButton }
                    sendButton(composer)
                }
            }
            .padding(.horizontal, Space.s)
            .padding(.top, Space.s)
            // The extra room is for a prompt being written: with the prompt gone, so is the room.
            .onChange(of: composer.draft.isEmpty) { _, isEmpty in
                if isEmpty, isExpanded { withAnimation(.snappy(duration: 0.22)) { isExpanded = false } }
            }
            // A written prompt keeps ⌘Return for sending; an empty one leaves it to a change waiting
            // for Accept.
            .onChange(of: isFocused && composer.canSend, initial: true) { _, keeps in
                project.setCommandReturnField(.prompt, active: keeps)
            }
            .onDisappear { project.setCommandReturnField(.prompt, active: false) }
            // What the next step runs with, right under where it is typed.
            ViewThatFits(in: .horizontal) {
                SessionSetupBar(tab: tab)
                SessionSetupBar(tab: tab, isCompact: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 30 + Space.s)
            .padding(.trailing, Space.s)
            .padding(.vertical, 6)
        }
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .task(
            id: [
                composer.mentionQuery ?? "\u{0}", composer.referenceQuery ?? "\u{0}",
                composer.commandQuery ?? "\u{0}",
                String(project.indexedFileCount ?? -1),
            ]
        ) {
            let found: [ComposerSuggestion]
            if let query = composer.mentionQuery {
                let own = await project.index.search(query, recents: project.recentFiles, limit: 8)
                // The rest of the workspace after the project's own files.
                let others = await project.linked.search(
                    query, in: app.linkedFolders(of: project.root), git: app.environment != nil ? app.git : nil,
                    limit: 3)
                found = own.map { .file($0.path) } + others.map { .linkedFile($0) }
            } else if let query = composer.referenceQuery {
                // A moment's pause, so a search is not started for every letter.
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                found = await ReferencePicker.suggestions(for: query, in: project, app: app, excluding: tab)
            } else if let query = composer.commandQuery {
                let root = project.root
                let claude = app.claudeDirectory
                // Claude Code's own commands are the ones the installed version says it has.
                let listed = app.claudeCode.listedCommands
                // The command files are read off the main thread; they may have changed since last time.
                let (templates, commands) = await Task.detached {
                    (
                        PromptTemplates.all(in: root),
                        SlashCommands.all(projectRoot: root, claudeDirectory: claude, listed: listed)
                    )
                }.value
                // The project's ready prompts first, then commands.
                found =
                    PromptTemplates.matching(query, in: templates).map { .template($0) }
                    + SlashCommands.matching(query, in: commands).map { .command($0) }
            } else {
                found = []
            }
            guard !Task.isCancelled else { return }
            suggestions = found
            highlighted = 0
        }
        // While the session rests at its prompt, what Claude Code suggests next is read off its input line.
        .task(id: tab.isAtPrompt) { await watchSuggestion() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Prompt composer")
    }

    /// The field: as tall as the prompt up to `growLimit`, then it scrolls.
    private func field(_ composer: ComposerState) -> some View {
        PromptField(
            composer: composer, draft: composer.draft, focusRequests: composer.focusRequests,
            projectRoot: sessionFolder.path, label: "Prompt for \(tab.title)", onKey: handle,
            onFocus: { isFocused = $0 }, onHeight: { promptHeight = $0 },
            onOpen: { project.open(URL(fileURLWithPath: $0), line: $1) }
        )
        .frame(height: fieldHeight)
        .overlay(alignment: .topLeading) {
            if let suggestion = offeredSuggestion {
                SuggestedPrompt(text: suggestion) { takeSuggestion() }
                    .padding(.leading, 5)
                    .frame(height: Self.lineRoom)
            } else if composer.draft.isEmpty {
                Text("Next step for \(tab.title).  @ file   # reply   / command   ⌘↩ sends")
                    .lineLimit(1)
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkTertiary)
                    .padding(.leading, 5)
                    .frame(height: Self.lineRoom)
                    .allowsHitTesting(false)
            }
        }
    }

    private func sendButton(_ composer: ComposerState) -> some View {
        Button {
            send()
        } label: {
            Image(systemName: "return")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(composer.canSend && !isWaitingForDecision ? Palette.accent : Palette.inkTertiary)
                .frame(width: 30, height: Self.lineRoom)
                .background(Palette.raised, in: .rect(cornerRadius: Radius.control))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!composer.canSend || isWaitingForDecision)
        .help(isWaitingForDecision ? "Answer the session's question first" : "Send to the session (⌘Return)")
        .accessibilityLabel("Send")
    }

    /// Offered once the prompt is taller than the field grows by itself.
    private var expandButton: some View {
        Button {
            withAnimation(.snappy(duration: 0.22)) { isExpanded.toggle() }
            tab.composer.requestFocus()
        } label: {
            Image(systemName: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.inkSecondary)
                .frame(width: 30, height: 22)
                .background(Palette.raised, in: .rect(cornerRadius: Radius.control))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isExpanded ? "Back to a field that fits the prompt (Esc)" : "More room to write")
        .accessibilityLabel(isExpanded ? "Shrink the prompt field" : "Enlarge the prompt field")
    }

    /// What matches the `@mention`, `#reference` or `/command` being typed; Tab or Return takes the highlighted row.
    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { offset, suggestion in
                Button {
                    accept(suggestion)
                } label: {
                    HStack(spacing: Space.s) {
                        Text(suggestion.title).font(.fcBody).foregroundStyle(Palette.ink)
                            .layoutPriority(1)
                        Text(suggestion.detail)
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkTertiary)
                            .truncationMode(suggestion.truncatesAtHead ? .head : .tail)
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, Space.m)
                    .frame(height: 24)
                    .background(offset == highlighted ? Palette.raised : .clear)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("Insert \(suggestion.title), \(suggestion.detail)")
            }
        }
        .padding(.vertical, 4)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestions")
    }

    private func accept(_ suggestion: ComposerSuggestion) {
        tab.composer.requestFocus()
        switch suggestion.kind {
        case .file(let path):
            let full = project.root.appendingPathComponent(path).path
            tab.composer.completeMention(with: ComposerState.reference(to: full, projectRoot: sessionFolder.path))
        case .linkedFile(let path):
            tab.composer.completeMention(with: ComposerState.reference(to: path, projectRoot: sessionFolder.path))
        case .command(let name):
            tab.composer.completeCommand(with: name)
        case .template(let text):
            tab.composer.draft = text
        case .turn(let reference, let transcript, let sessionTitle):
            let composer = tab.composer
            Task {
                let text = await ReferencePicker.text(
                    for: reference, transcript: transcript, sessionTitle: sessionTitle)
                if let text { composer.completeReference(with: text) }
            }
        }
    }

    /// A key from the field. Returns whether it was used here; otherwise the field does what it does.
    private func handle(_ key: PromptKey) -> Bool {
        if key == .send {
            send()
            return true
        }
        if showsSuggestions { return handleSuggestionKey(key) }
        switch key {
        case .up: return tab.composer.recall(-1)
        case .down: return tab.composer.recall(1)
        case .tab: return takeSuggestion()
        case .escape:
            guard isExpanded else { return false }
            withAnimation(.snappy(duration: 0.22)) { isExpanded = false }
            return true
        default: return false
        }
    }

    private func handleSuggestionKey(_ key: PromptKey) -> Bool {
        switch key {
        case .up: highlighted = (highlighted - 1 + suggestions.count) % suggestions.count
        case .down: highlighted = (highlighted + 1) % suggestions.count
        case .newline, .tab:
            guard suggestions.indices.contains(highlighted) else { return false }
            accept(suggestions[highlighted])
        case .escape: dismissedDraft = tab.composer.draft
        case .send: return false
        }
        return true
    }

    private func send() {
        guard !isWaitingForDecision, let terminal = tab.terminal, terminal.isRunning,
            let text = tab.composer.takeDraft()
        else { return }
        terminal.submit(text)
        isExpanded = false
        // The step just asked for is what to watch now, wherever the reader had scrolled to.
        project.navigator.goToEnd()
    }
}
