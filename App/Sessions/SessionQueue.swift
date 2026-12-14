import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI
import TerminalKit

// MARK: The queue of a session

extension SessionTab {
    /// Whether the session is in the middle of a step: working, or waiting for a decision.
    var isBusy: Bool {
        guard isRunning else { return false }
        switch activity.status {
        case .working(inBackground: false), .needsInput: return true
        default: return false
        }
    }

    /// Whether ending the session loses nothing: it rests, with no background work and no prompt waiting.
    var endsWithoutAsking: Bool {
        guard isClaude, isRunning else { return true }
        guard promptQueue.isEmpty else { return false }
        switch activity.status {
        case .working, .needsInput: return false
        default: return true
        }
    }

    /// Whether a prompt sent now is kept for when the step ends.
    /// Also while others wait: a new prompt takes its place behind them.
    var holdsNewPrompts: Bool { Preferences.queuesPrompts && (isBusy || (isRunning && !promptQueue.isEmpty)) }

    /// An event of the main conversation: the end of a step sends the next prompt that waits.
    func noteStepEnd(of event: HookEvent) {
        switch event.name {
        case "Stop":
            reportedStepEnds += 1
            stepEnded(backgroundWork: event.hasBackgroundWork)
        case "StopFailure":
            reportedStepEnds += 1
            promptQueue.stepBroke()
        case "PostCompact":
            // A compaction is not a step, but it ends in rest the way one does.
            reportedStepEnds += 1
            if isCompactingForQueue {
                isCompactingForQueue = false
                sendNextQueued()
            }
        default:
            break
        }
    }

    /// A step ended by itself. With work still running in the background the queue waits: Claude Code
    /// starts a step of its own when that work reports. Otherwise the conversation is compacted first
    /// when it has grown past the share the user set, and then the next prompt goes out.
    private func stepEnded(backgroundWork: Bool) {
        guard !backgroundWork else {
            _ = promptQueue.stepEnded(backgroundWork: true)
            return
        }
        autoCompact.threshold = Preferences.autoCompactThreshold
        guard autoCompact.threshold != nil else {
            sendNextQueued()
            return
        }
        let ends = reportedStepEnds
        Task { [weak self] in
            // The reading of the step that just ended comes with the status line, a moment after it.
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, ends == reportedStepEnds, isAtPrompt, let terminal, terminal.isRunning else { return }
            if autoCompact.stepEnded(contextFraction: contextUsage?.fraction) {
                isCompactingForQueue = true
                terminal.submit("/compact")
            } else {
                sendNextQueued()
            }
        }
    }

    /// The terminal says the session rests. After a step that ended by itself its events say so too;
    /// when they do not, the step was interrupted (no event fires for Esc) and the queue waits for a
    /// word. A session without events has only this report, which then counts as the end of the step.
    func noteTerminalCameToRest() {
        guard !promptQueue.isEmpty else { return }
        let seen = reportedStepEnds
        Task { [weak self] in
            // The report and the event travel by different roads; either may arrive first.
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, seen == reportedStepEnds, isAtPrompt, !isCompactingForQueue else { return }
            if activity.hasReceivedEvents { promptQueue.stepBroke() } else { sendNextQueued() }
        }
    }

    /// Sends the prompt at the head of the queue, when the queue is not held and the session can take it.
    func sendNextQueued() {
        guard let terminal, terminal.isRunning, let text = promptQueue.stepEnded() else { return }
        deliver(text, to: terminal)
    }

    /// Carries on after an interrupted step.
    func resumeQueue() {
        guard let terminal, terminal.isRunning else { return }
        if let text = promptQueue.resume(sessionRests: isAtPrompt) { deliver(text, to: terminal) }
    }

    /// Sends a prompt straight to Claude Code, past the queue: into the running step when there is one
    /// (Claude Code delivers it once the tool calls in hand finish), as the next step otherwise.
    func sendPastQueue(_ text: String) {
        guard let terminal, terminal.isRunning else { return }
        terminal.submit(text)
    }

    /// Sends one queued prompt now, ahead of its turn. While the session works Claude Code takes it into
    /// the running step, once the tool calls in hand have finished.
    func sendNow(_ id: PromptQueue.Item.ID) {
        guard let terminal, terminal.isRunning, let text = promptQueue.remove(id) else { return }
        terminal.submit(text)
    }

    private func deliver(_ text: String, to terminal: TerminalSession) {
        Task {
            // Claude Code draws its prompt line a moment after it reports the end of the step.
            try? await Task.sleep(for: .milliseconds(250))
            guard terminal.isRunning else {
                promptQueue.add(text)
                return
            }
            terminal.submit(text)
        }
    }
}

// MARK: The queue above the prompt line

/// The prompts that wait for the session's step to end, above the line they were written in: each can
/// be sent ahead of its turn, taken back to be changed, moved or dropped. Under them, read-only, what
/// waits in Claude Code's own queue (typed in its terminal while it worked).
struct PromptQueueStrip: View {
    @Environment(ProjectModel.self) private var project
    let tab: SessionTab

    /// What Claude Code holds itself, as the open conversation's record tells it.
    private var heldByClaudeCode: [QueuedPrompt] {
        guard tab.isBusy, let conversation = project.navigator.conversation,
            conversation.sessionID == tab.currentSessionID
        else { return [] }
        return conversation.queuedPrompts
    }

    var body: some View {
        let queue = tab.promptQueue
        let theirs = heldByClaudeCode
        if !queue.isEmpty || !theirs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if !queue.isEmpty { heading(queue) }
                ForEach(Array(queue.items.enumerated()), id: \.element.id) { offset, item in
                    QueuedPromptRow(
                        tab: tab, item: item, position: offset + 1, isFirst: offset == 0,
                        isLast: offset == queue.count - 1)
                }
                ForEach(theirs) { prompt in
                    HStack(spacing: Space.s) {
                        Image(systemName: "terminal")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Palette.inkTertiary)
                            .frame(width: 22)
                        Text(prompt.text.replacingOccurrences(of: "\n", with: " "))
                            .font(.fcBody)
                            .foregroundStyle(Palette.inkSecondary)
                            .lineLimit(1)
                        Spacer(minLength: Space.s)
                        Text("in Claude Code").font(.fcCaption).foregroundStyle(Palette.inkTertiary).fixedSize()
                    }
                    .padding(.leading, Space.s)
                    .padding(.trailing, Space.m)
                    .frame(height: 24)
                    .help(
                        "Typed in the terminal while Claude worked. "
                            + "Claude Code delivers it when the tool calls in hand finish."
                    )
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 3)
            .background(Palette.canvas.opacity(0.5))
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Prompt queue")
        }
    }

    private func heading(_ queue: PromptQueue) -> some View {
        HStack(spacing: Space.s) {
            Image(systemName: queue.isPaused ? "pause.fill" : "text.append")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(queue.isPaused ? Palette.needsInput : Palette.inkTertiary)
                .frame(width: 22)
            Text(
                queue.isPaused
                    ? "Queue held: the last step did not finish"
                    : queue.isWaitingForBackground
                        ? "Queue · \(queue.count) · waits for the background work to end" : "Queue · \(queue.count)"
            )
            .font(.fcCaption.weight(.medium))
            .foregroundStyle(queue.isPaused ? Palette.needsInput : Palette.inkSecondary)
            .lineLimit(1)
            if !queue.isPaused, !queue.isWaitingForBackground {
                Text("one is sent each time a step ends")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.s)
            if queue.isPaused || queue.isWaitingForBackground {
                Button("Send next") { tab.resumeQueue() }
                    .buttonStyle(.plain)
                    .font(.fcCaption.weight(.medium))
                    .foregroundStyle(Palette.accent)
                    .help("Carry on with the queue")
            }
            Button("Clear") { tab.promptQueue.clear() }
                .buttonStyle(.plain)
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
                .help("Drop every queued prompt")
        }
        .padding(.leading, Space.s)
        .padding(.trailing, Space.m)
        .frame(height: 22)
    }
}

private struct QueuedPromptRow: View {
    let tab: SessionTab
    let item: PromptQueue.Item
    let position: Int
    let isFirst: Bool
    let isLast: Bool
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: Space.s) {
            Text("\(position)")
                .font(.code(size: 10))
                .foregroundStyle(Palette.inkTertiary)
                .frame(width: 22)
            Text(item.text.replacingOccurrences(of: "\n", with: " "))
                .font(.fcBody)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .help(item.text)
            Spacer(minLength: Space.s)
            if isHovered {
                if !isFirst { action("chevron.up", "Move up") { tab.promptQueue.move(item.id, by: -1) } }
                if !isLast { action("chevron.down", "Move down") { tab.promptQueue.move(item.id, by: 1) } }
                action("pencil", "Take back into the prompt line to change it") {
                    guard let text = tab.promptQueue.remove(item.id) else { return }
                    let draft = tab.composer.draft
                    tab.composer.draft = draft.isEmpty ? text : text + "\n" + draft
                    tab.composer.requestFocus()
                }
                action("paperplane", tab.isBusy ? "Send now, into the running step" : "Send now") {
                    tab.sendNow(item.id)
                }
                action("xmark", "Drop from the queue") { tab.promptQueue.remove(item.id) }
            }
        }
        .padding(.leading, Space.s)
        .padding(.trailing, Space.m)
        .frame(height: 24)
        .background(isHovered ? Palette.raised.opacity(0.5) : .clear)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(tab.isBusy ? "Send Now, into the Running Step" : "Send Now") { tab.sendNow(item.id) }
            Button("Move Up") { tab.promptQueue.move(item.id, by: -1) }.disabled(isFirst)
            Button("Move Down") { tab.promptQueue.move(item.id, by: 1) }.disabled(isLast)
            Divider()
            Button("Drop from the Queue") { tab.promptQueue.remove(item.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Queued prompt \(position): \(item.text)")
        .accessibilityAction(named: "Send now") { tab.sendNow(item.id) }
        .accessibilityAction(named: "Drop from the queue") { tab.promptQueue.remove(item.id) }
    }

    private func action(_ symbol: String, _ help: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Palette.inkSecondary)
                .frame(width: 18, height: 18)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(help)
    }
}

extension ProjectModel {
    /// Names a project of the workspace in the prompt of the session on screen: the same as dragging
    /// the project's heading there.
    func referInPrompt(to folder: URL) {
        guard let tab = sessions.activeClaude, tab.isRunning else { return }
        let from = tab.workspaceFolder ?? root
        tab.composer.add([.reference(ComposerState.reference(to: folder.path, projectRoot: from.path))])
        focusComposer()
    }
}
