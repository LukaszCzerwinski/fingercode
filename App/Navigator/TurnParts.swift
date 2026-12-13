import ClaudeBridge
import DesignSystem
import EditorKit
import FingerCodeCore
import SwiftUI

/// Text that may run to hundreds of lines, shown by its first lines with a button for the rest. Text
/// that is not long is shown whole: nothing ends in an ellipsis without a way to read on.
struct FoldedText: View {
    @Environment(ProjectModel.self) private var project
    @Environment(\.searchHighlight) private var searchHighlight
    /// What the open or closed state is remembered under, with the conversation's other rows.
    let id: String
    let text: String
    let font: Font
    let color: Color
    /// How many lines are shown while folded.
    let lines: Int

    /// Judged from the text, not from its layout: more lines than are shown, or about as many characters
    /// as fill them.
    private var isLong: Bool {
        var breaks = 0
        for character in text where character.isNewline {
            breaks += 1
            if breaks >= lines { return true }
        }
        return text.count > lines * 110
    }

    var body: some View {
        let isLong = isLong
        let isOpen = !isLong || project.navigator.isExpanded(id)
        VStack(alignment: .leading, spacing: 4) {
            Text(AttributedString(text).highlighting(searchHighlight))
                .font(font)
                .lineSpacing(3)
                .foregroundStyle(color)
                .textSelection(.enabled)
                .lineLimit(isOpen ? nil : lines)
                .fixedSize(horizontal: false, vertical: true)
            if isLong {
                Button(isOpen ? "Show less" : "Show all") { project.navigator.toggle(id) }
                    .buttonStyle(.plain)
                    .font(.fcCaption.weight(.medium))
                    .foregroundStyle(Palette.accent)
                    .focusEffectDisabled()
            }
        }
    }
}

struct PromptView: View {
    @Environment(\.searchHighlight) private var searchHighlight
    let id: String
    let prompt: Prompt
    let isCurrent: Bool

    private var caption: String? {
        switch prompt.kind {
        case .typed: nil
        case .command: "Command"
        case .shell: "Shell"
        case .compactionSummary: "Summary after compaction"
        case .automatic(let source): source
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let caption {
                Text(caption).font(.fcCaption).foregroundStyle(Palette.inkTertiary)
            }
            if prompt.kind == .compactionSummary {
                // A summary runs to pages; its opening says what it is.
                FoldedText(id: id, text: prompt.text, font: .code(size: 12), color: Palette.ink, lines: 6)
            } else {
                // The prompt is the step's heading: heavier than the reply under it, no box around it.
                Text(AttributedString(prompt.text.isEmpty ? "(no text)" : prompt.text).highlighting(searchHighlight))
                    .font(prompt.kind == .typed ? .fcBody.weight(.semibold) : .code(size: 12))
                    .lineSpacing(3)
                    .foregroundStyle(isCurrent || prompt.kind != .typed ? Palette.ink : Palette.ink.opacity(0.92))
                    .textSelection(.enabled)
                    // Its full height whatever it is offered: a text given less shortens a line to "…".
                    .fixedSize(horizontal: false, vertical: true)
            }
            ReferenceChips(references: TurnReference.all(in: prompt.text))
            if prompt.imageCount > 0 {
                Text("\(prompt.imageCount) image\(prompt.imageCount == 1 ? "" : "s") attached")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 20, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("You: \(prompt.text)")
    }
}

/// A line across the conversation for things that are neither text nor tools.
struct MarkerRow: View {
    let marker: Marker

    private var content: (text: String, color: Color, detail: String?) {
        switch marker.kind {
        case .compaction(let trigger, let tokens):
            let how = trigger == "manual" ? "Context compacted on request" : "Context compacted"
            return (tokens.map { "\(how) at \($0.formatted()) tokens" } ?? how, Palette.inkSecondary, nil)
        case .interrupted: return ("Interrupted", Palette.inkSecondary, nil)
        case .apiError(let message): return ("Error", Palette.error, message)
        case .modelChanged(let model): return ("Model changed to \(model)", Palette.inkSecondary, nil)
        case .commandOutput(let text): return ("Output", Palette.inkSecondary, text)
        case .notice(let text): return ("Notice", Palette.inkSecondary, text)
        }
    }

    var body: some View {
        let content = content
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Space.s) {
                Rectangle().fill(Palette.line).frame(width: 14, height: 1)
                Text(content.text)
                    .font(.fcCaption)
                    .foregroundStyle(content.color)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Rectangle().fill(Palette.line).frame(minWidth: 14, maxWidth: .infinity).frame(height: 1)
            }
            .accessibilityElement(children: .combine)
            if let detail = content.detail, !detail.isEmpty {
                FoldedText(
                    id: marker.id, text: detail, font: .code(size: 12), color: Palette.inkSecondary, lines: 12
                )
                .padding(.leading, 22)
            }
        }
    }
}
