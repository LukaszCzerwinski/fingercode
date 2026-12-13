import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// A session's conversation as turns, with an outline of its prompts for jumping around.
struct NavigatorView: View {
    @Environment(ProjectModel.self) private var project
    let conversation: Conversation
    @FocusState private var isFocused: Bool
    /// Whether the reader's own scrolling is moving the list right now.
    @State private var isUserScrolling = false

    var body: some View {
        let navigator = project.navigator
        GeometryReader { geometry in
            // The outline needs room beside the conversation; in a narrow panel the conversation wins
            // and prompts are reached with Previous and Next Prompt.
            let showsOutline = geometry.size.width >= Self.outlineThreshold
            HStack(spacing: 0) {
                if showsOutline {
                    OutlineView(conversation: conversation)
                        .frame(width: min(240, max(180, geometry.size.width * 0.26)))
                    Rectangle().fill(Palette.line).frame(width: 1)
                }
                turnList
            }
        }
        // The keyboard target is a view of its own behind the conversation, not the conversation itself:
        // a focusable container has its focus looked up again through its whole subtree on every update
        // while an assistive client is attached, which made each appended step expensive.
        .background {
            Palette.canvas
                .focusable()
                .focusEffectDisabled()
                .focused($isFocused)
                .onKeyPress(phases: [.down, .repeat]) { press in
                    // Arrow, Home and End presses also carry "numeric pad" and "function": only the four
                    // modifier keys say whether this is Command alone.
                    let held = press.modifiers.intersection([.command, .shift, .option, .control])
                    guard held == .command else { return .ignored }
                    switch press.characters {
                    case "f":
                        navigator.beginSearch()
                        return .handled
                    case "[":
                        navigator.goBack()
                        return .handled
                    case "]":
                        navigator.goForward()
                        return .handled
                    default: break
                    }
                    switch press.key {
                    case .upArrow: navigator.step(by: -1)
                    case .downArrow: navigator.step(by: 1)
                    case .home: navigator.goToStart()
                    case .end: navigator.goToEnd()
                    default: return .ignored
                    }
                    return .handled
                }
        }
        .onAppear { isFocused = true }
        .simultaneousGesture(TapGesture().onEnded { isFocused = true })
    }

    // Wider than the panel can get beside the editor: the outline is for the panel as the main area.
    static let outlineThreshold: CGFloat = 700

    /// The turn at the top of the list. Bound both ways: jumping sets it, and scrolling by hand moves it,
    /// so the outline follows the reader.
    ///
    /// A list that follows its end is held by no turn. One held at a turn keeps that turn in place when
    /// its room changes, which undoes the move to the end (macOS 27.2: a card opening under the list
    /// took the last lines with it).
    private var position: Binding<Turn.ID?> {
        Binding(
            get: { project.navigator.follow.isFollowing ? nil : project.navigator.listPosition },
            set: { project.navigator.listReported($0) })
    }

    /// A fork has its parent's conversation in Claude Code but no transcript of its own until it is asked
    /// something (seen with Claude Code 2.1.340).
    private var emptyNote: String {
        let tab = project.navigator.openSession.flatMap { project.sessions.liveTab(forSession: $0.id) }
        if let tab, tab.lineage?.task == nil, let parent = project.parent(of: tab) {
            return "This fork continues from \(parent.title). Its own steps appear after its first prompt."
        }
        return "Nothing has been said in this session yet."
    }

    /// What the list's end is called, for scrolling to it.
    private enum ListEnd: Hashable {
        case mark
    }

    private var turnList: some View {
        ScrollViewReader { proxy in
            turnScroll
                // While the list is followed, whatever moves its end away brings it back into view: a
                // reply being written, a card or a taller prompt field taking room below.
                .onScrollGeometryChange(for: ScrollFollow.Metrics.self) { geometry in
                    ScrollFollow.Metrics(
                        offset: geometry.contentOffset.y,
                        contentHeight: geometry.contentSize.height + geometry.contentInsets.bottom,
                        viewportHeight: geometry.containerSize.height)
                } action: { old, new in
                    if project.navigator.listScrolled(from: old, to: new, userIsScrolling: isUserScrolling) {
                        scrollToEnd(proxy)
                    }
                }
                .onScrollPhaseChange { _, phase in
                    isUserScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
                }
                .onChange(of: project.navigator.endRequests) { scrollToEnd(proxy) }
        }
        .overlay(alignment: .bottomTrailing) {
            if !project.navigator.follow.isFollowing {
                LatestButton(hasNew: project.navigator.hasNewBelow) { project.navigator.goToEnd() }
                    .padding(Space.m)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: project.navigator.follow.isFollowing)
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(ListEnd.mark, anchor: .bottom) }
    }

    private var turnScroll: some View {
        let navigator = project.navigator
        return ScrollView {
            VStack(spacing: 0) {
                turnRows
                // Outside the turns, so it is never taken for the turn at the top of the list.
                Color.clear.frame(height: 1).id(ListEnd.mark)
            }
        }
        .environment(\.searchHighlight, navigator.highlightedText)
        .environment(
            \.openURL,
            OpenURLAction { url in
                // A reference to a turn opens that turn; a file named in a reply opens in the editor;
                // everything else goes to the system.
                if let reference = TurnReference(url: url) {
                    project.open(reference)
                    return .handled
                }
                guard let target = FileReference.target(of: url) else { return .systemAction }
                project.open(target.file, line: target.line, column: target.column)
                return .handled
            }
        )
        .scrollPosition(id: position, anchor: .top)
        // Open at the end: the latest exchange is what people come back for. Only that: when the list's
        // room or content changes, keeping the end in view is `ScrollFollow`'s work. Left to the scroll
        // view, a list that lost room said it had moved to its end and stayed where it was (macOS 27.2).
        .defaultScrollAnchor(.bottom, for: .initialOffset)
    }

    private var turnRows: some View {
        let navigator = project.navigator
        // Every step is laid out, not only those on screen. A lazy stack guesses the height of steps it
        // has not built, and steps differ by thousands of points: when the reader scrolled up into one,
        // the guess was replaced by the real height and the text under their eyes moved (in a model of
        // this list, by 800 to 1,600 points at a time). Sessions have few steps, and a step already
        // builds all of its rows, so little was saved by leaving the others out.
        return VStack(alignment: .leading, spacing: Space.l) {
            if conversation.turns.isEmpty {
                Text(emptyNote)
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
            }
            ForEach(Array(conversation.turns.enumerated()), id: \.element.id) { index, turn in
                TurnView(turn: turn, number: index + 1, isCurrent: turn.id == navigator.currentTurnID)
                    .equatable()
                    .id(turn.id)
            }
            if conversation.unrecognisedEntryCount > 0 {
                Text(
                    "\(conversation.unrecognisedEntryCount) transcript entries are of a kind "
                        + "this version of FingerCode does not know and are not shown."
                )
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
            }
        }
        .scrollTargetLayout()
        .padding(Space.l)
        .frame(maxWidth: 860, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Shown over the list once the reader has scrolled away from its end: one click goes back there, and
/// the list follows the session again.
private struct LatestButton: View {
    let hasNew: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold))
                Text(hasNew ? "New below" : "Latest").font(.fcCaption.weight(.medium))
            }
            .foregroundStyle(hasNew ? Palette.onAccent : Palette.ink)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(hasNew ? Palette.accent : Palette.raised, in: .rect(cornerRadius: Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(hasNew ? .clear : Palette.line))
            .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("Go to the end and follow the session (⌘End)")
        .accessibilityLabel(hasNew ? "New steps below. Go to the end" : "Go to the end")
    }
}

/// One step of a session: what was asked, what was done about it, and what it cost. Steps are numbered
/// and hang on a line down the left edge, so a long session reads as a sequence rather than as a chat.
private struct TurnView: View, Equatable {
    @Environment(ProjectModel.self) private var project
    let turn: Turn
    let number: Int
    let isCurrent: Bool

    /// A step whose content did not change is not evaluated or laid out again when the session appends
    /// to a later one; what it reads from the project is still tracked by observation.
    nonisolated static func == (lhs: TurnView, rhs: TurnView) -> Bool {
        lhs.number == rhs.number && lhs.isCurrent == rhs.isCurrent && lhs.turn == rhs.turn
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            VStack(spacing: 5) {
                Text(number < 10 ? "0\(number)" : "\(number)")
                    .font(.code(size: 11))
                    .foregroundStyle(isCurrent ? Palette.accent : Palette.inkTertiary)
                    .frame(height: 20)
                    .accessibilityLabel("Step \(number)")
                Rectangle()
                    .fill(isCurrent ? Palette.accent.opacity(0.55) : Palette.line)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 22)
            VStack(alignment: .leading, spacing: Space.s) {
                PromptView(id: "prompt-\(turn.id)", prompt: turn.prompt, isCurrent: isCurrent)
                ForEach(turn.items) { item in
                    switch item {
                    case .text(_, let markdown): MarkdownView(markdown)
                    case .thinking(let id, let text): ThinkingRow(id: id, text: text)
                    case .tool(let call): ToolCallRow(call: call)
                    case .marker(let marker): MarkerRow(marker: marker)
                    }
                }
                footer
            }
            .padding(.bottom, Space.s)
        }
    }

    /// Time alone for today, with the day otherwise.
    private static func timestamp(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    @ViewBuilder private var footer: some View {
        let parts = [
            turn.startedAt.map(Self.timestamp),
            turn.durationMilliseconds.map {
                Duration.milliseconds($0).formatted(.units(allowed: [.minutes, .seconds]))
            },
            turn.model,
            turn.contextTokens.map { "\(TokenCount.short($0)) in context" },
            turn.wasInterrupted ? "interrupted" : nil,
        ].compactMap { $0 }
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            // One run of text, so a narrow panel wraps it between items instead of inside each one.
            Text(parts.joined(separator: "  ·  "))
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
            if !turn.editedFiles.isEmpty {
                let count = turn.editedFiles.count
                Button("\(count) file\(count == 1 ? "" : "s") edited") {
                    project.changes.show(.init(step: number, of: turn, projectRoot: project.root.path))
                    project.revealEditor()
                }
                .buttonStyle(.plain)
                .font(.fcCaption.weight(.medium))
                .foregroundStyle(Palette.accent)
                .fixedSize()
                .help("Show what this step changed, in the editor area")
            }
            Spacer(minLength: 0)
            if let session = project.navigator.openSession,
                project.navigator.stars.isStarred(turn.id, in: session.id)
            {
                Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Palette.accent)
                    .accessibilityLabel("Starred")
            }
            actions
        }
    }

    /// The running session this conversation belongs to: where a quote can be sent.
    private var liveTab: SessionTab? {
        project.navigator.openSession.flatMap { project.sessions.liveTab(forSession: $0.id) }
    }

    private var actions: some View {
        Menu {
            let reply = ConversationMarkdown.reply(of: turn)
            Button("Copy Reply") { Pasteboard.copy(reply) }.disabled(reply.isEmpty)
            Button("Copy Prompt") { Pasteboard.copy(turn.prompt.text) }
            Button("Copy Turn as Markdown") { Pasteboard.copy(ConversationMarkdown.turn(turn)) }
            if let session = project.navigator.openSession {
                Divider()
                let isStarred = project.navigator.stars.isStarred(turn.id, in: session.id)
                Button(isStarred ? "Remove Star" : "Star This Turn") {
                    project.navigator.stars.toggle(turn.id, in: session.id)
                }
            }
            Divider()
            ReferenceActions(turn: turn)
            if let tab = liveTab {
                Divider()
                Button("Quote Reply in Composer") {
                    tab.composer.quote(ConversationMarkdown.quoted(reply))
                    tab.composer.requestFocus()
                }
                .disabled(reply.isEmpty)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.inkTertiary)
                .frame(width: 22, height: 16)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Copy or quote this turn")
        .accessibilityLabel("Turn actions")
    }
}
