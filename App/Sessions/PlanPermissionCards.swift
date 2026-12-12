import ClaudeBridge
import DesignSystem
import SwiftUI

// MARK: Plan

struct PlanCard: View {
    let plan: PlanProposal
    let submit: (Data) -> Void
    @State private var isRevising = false
    @State private var feedback = ""
    @FocusState private var isFeedbackFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Claude has a plan and waits for your go-ahead.")
                .font(.fcBody.weight(.semibold))
                .foregroundStyle(Palette.ink)
            if let text = plan.plan {
                ScrollView {
                    MarkdownView(text)
                        .padding(Space.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 300)
                .fixedSize(horizontal: false, vertical: true)
                .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
                .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
            } else {
                Text("The plan itself is shown in the session's terminal.")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
            }
            if isRevising {
                NoteField(prompt: "What should change in the plan?", text: $feedback, isFocused: $isFeedbackFocused) {
                    submit(plan.rejection(feedback: feedback))
                }
            }
            HStack(spacing: Space.s) {
                Spacer(minLength: 0)
                if isRevising {
                    Button("Cancel") { isRevising = false }.buttonStyle(QuietButtonStyle())
                    Button("Send Back to Planning") { submit(plan.rejection(feedback: feedback)) }
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    Button("Ask for Changes…") {
                        isRevising = true
                        isFeedbackFocused = true
                    }
                    .buttonStyle(QuietButtonStyle())
                    Button("Approve Plan") { submit(plan.approval()) }
                        .buttonStyle(PrimaryButtonStyle())
                        .help("Claude leaves plan mode and starts on the plan")
                }
            }
        }
    }
}

// MARK: Permission

struct PermissionCard: View {
    let permission: PermissionAsk
    let submit: (Data) -> Void
    @State private var isRefusing = false
    @State private var note = ""
    @FocusState private var isNoteFocused: Bool

    private var title: String {
        MCPToolName.parse(permission.tool).map { "\($0.server) › \($0.tool)" } ?? permission.tool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Allow").font(.fcBody).foregroundStyle(Palette.inkSecondary)
                Text(title).font(.fcBody.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                if let summary = permission.summary, summary != permission.detail {
                    Text(summary)
                        .font(.code(size: 11.5))
                        .foregroundStyle(Palette.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            if !permission.detail.isEmpty {
                ScrollView([.horizontal, .vertical]) {
                    Text(permission.detail)
                        .font(.code(size: 12))
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .padding(Space.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 150)
                .fixedSize(horizontal: false, vertical: true)
                .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
                .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
            }
            ForEach(permission.suggestions) { suggestion in
                Button {
                    submit(permission.allow(applying: suggestion))
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Palette.inkTertiary)
                        Text(suggestion.title)
                            .font(.fcBody)
                            .foregroundStyle(Palette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(ActionRowStyle())
                .help("Allows this call and keeps that answer")
            }
            if isRefusing {
                NoteField(prompt: "What should Claude do instead?", text: $note, isFocused: $isNoteFocused) {
                    submit(permission.deny(message: note))
                }
            }
            HStack(spacing: Space.s) {
                Spacer(minLength: 0)
                if isRefusing {
                    Button("Cancel") { isRefusing = false }.buttonStyle(QuietButtonStyle())
                    Button("Deny") { submit(permission.deny(message: note)) }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Button("Deny…") {
                        isRefusing = true
                        isNoteFocused = true
                    }
                    .buttonStyle(QuietButtonStyle())
                    .help("Refuse this call; you can say what to do instead")
                    Button("Allow Once") { submit(permission.allow()) }
                        .buttonStyle(PrimaryButtonStyle())
                }
            }
        }
    }
}
