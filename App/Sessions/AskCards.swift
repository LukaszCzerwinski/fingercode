import ClaudeBridge
import DesignSystem
import SwiftUI

/// What a session is waiting to hear from the user, shown where the next step is typed: a question with
/// its options, a plan to approve, a tool call to allow, or a form an MCP server sent. The answer goes
/// back through the session's hook, so Claude Code never opens its own dialog; "In Terminal" hands the
/// question to that dialog instead.
///
/// Nothing here takes the keyboard by itself: a Return meant for the editor or the prompt must never
/// approve a tool call. The keys work once the card has been clicked.
struct AskDock: View {
    let tab: SessionTab

    var body: some View {
        if let pending = tab.currentAsk {
            VStack(spacing: 0) {
                Rectangle().fill(Palette.line).frame(height: 1)
                AskCard(tab: tab, pending: pending, waiting: tab.pendingAsks.count - 1)
                    .id(pending.id)
            }
            .background(Palette.surface, ignoresSafeAreaEdges: [])
            .transition(.opacity)
        }
    }
}

private struct AskCard: View {
    let tab: SessionTab
    let pending: PendingAsk
    let waiting: Int

    private var kind: (label: String, terminalHelp: String) {
        switch pending.ask {
        case .question: ("QUESTION", "Answer in Claude Code's own dialog instead")
        case .plan: ("PLAN", "Decide in Claude Code's own dialog, where the mode to continue in can be chosen")
        case .permission: ("PERMISSION", "Decide in Claude Code's own dialog instead")
        case .elicitation: ("MCP REQUEST", "Answer in Claude Code's own dialog instead")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                ActivityGlyph(.waiting, color: Palette.needsInput)
                Text(kind.label)
                    .font(.code(size: 10))
                    .tracking(1.2)
                    .foregroundStyle(Palette.needsInput)
                if pending.agentID != nil {
                    Text("from a subagent").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                }
                if waiting > 0 {
                    Text("+\(waiting) more waiting").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                }
                Spacer(minLength: Space.s)
                Button("In Terminal") { tab.leaveToTerminal(pending) }
                    .buttonStyle(.plain)
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .help(kind.terminalHelp)
            }
            switch pending.ask {
            case .question(let questions):
                QuestionCard(questions: questions) { tab.answer(pending, with: $0) }
            case .plan(let plan):
                PlanCard(plan: plan) { tab.answer(pending, with: $0) }
            case .permission(let permission):
                PermissionCard(permission: permission) { tab.answer(pending, with: $0) }
            case .elicitation(let request):
                ElicitationCard(request: request) { tab.answer(pending, with: $0) }
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.m)
        .padding(.vertical, Space.s + 2)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.needsInput).frame(width: 2) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tab.title) asks: \(kind.label.lowercased())")
    }
}

/// A line to say something back with: Return sends it.
struct NoteField: View {
    let prompt: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let send: () -> Void

    var body: some View {
        TextField(prompt, text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.fcBody)
            .lineLimit(1...5)
            .padding(.horizontal, Space.s)
            .padding(.vertical, 6)
            .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
            .focused(isFocused)
            .onSubmit(send)
            .accessibilityLabel(prompt)
    }
}
