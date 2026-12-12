import ClaudeBridge
import DesignSystem
import EditorKit
import FingerCodeCore
import SwiftUI

struct PromptView: View {
    @Environment(\.searchHighlight) private var searchHighlight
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
            // The prompt is the step's heading: heavier than the reply under it, no box around it.
            Text(AttributedString(prompt.text.isEmpty ? "(no text)" : prompt.text).highlighting(searchHighlight))
                .font(prompt.kind == .typed ? .fcBody.weight(.semibold) : .code(size: 12))
                .lineSpacing(3)
                .foregroundStyle(isCurrent || prompt.kind != .typed ? Palette.ink : Palette.ink.opacity(0.92))
                .textSelection(.enabled)
                .lineLimit(prompt.kind == .compactionSummary ? 6 : nil)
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
            if let detail = content.detail, !detail.isEmpty {
                Text(detail)
                    .font(.code(size: 12))
                    .foregroundStyle(Palette.inkSecondary)
                    .lineLimit(12)
                    .textSelection(.enabled)
                    .padding(.leading, 22)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
