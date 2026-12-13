import DesignSystem
import SwiftUI

/// What the Steps view shows while a session's transcript is read: the outline of the steps to come,
/// fading out downwards, under a line that says what is going on.
///
/// Nothing appears for the first moments, because most sessions are read sooner than a loader can be
/// taken in, and one that flashes is worse than none. The only motion is the glyph and the light on the
/// caption, both Core Animation: they keep moving while the main thread lays out a long conversation.
struct ConversationLoader: View {
    @State private var isShown = false

    /// How long reading may take before anything is shown.
    private static let patience = Duration.milliseconds(180)

    /// The rows of one outlined step, as fractions of the column's width: a prompt, then lines of a reply
    /// and one-line tool calls.
    private enum Row {
        case prompt(CGFloat), text(CGFloat), tool(CGFloat)
    }

    private static let steps: [[Row]] = [
        [.prompt(0.46), .text(0.92), .text(0.78), .tool(0.34), .tool(0.41), .text(0.63)],
        [.prompt(0.31), .tool(0.38), .tool(0.29), .tool(0.44), .text(0.88), .text(0.52)],
        [.prompt(0.58), .text(0.84), .text(0.9), .text(0.37)],
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(spacing: Space.s) {
                ActivityGlyph(.thinking, color: Palette.inkSecondary)
                    .frame(width: 22)
                ShimmerText("Reading the conversation", size: 12, weight: .medium, color: Palette.inkSecondary)
            }
            VStack(alignment: .leading, spacing: Space.l) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { _, rows in
                    step(rows)
                }
            }
            // The outline thins out: it stands for "more below", not for a number of steps.
            .mask(LinearGradient(colors: [.black, .black.opacity(0.15)], startPoint: .top, endPoint: .bottom))
        }
        .padding(Space.l)
        .frame(maxWidth: 860, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(isShown ? 1 : 0)
        .animation(.easeOut(duration: 0.22), value: isShown)
        .task {
            try? await Task.sleep(for: Self.patience)
            if !Task.isCancelled { isShown = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading the conversation")
    }

    /// One step in the shape `TurnView` gives it: a number's place, the line down the left edge, rows.
    private func step(_ rows: [Row]) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            VStack(spacing: 5) {
                bar(height: 7, opacity: 0.9).frame(width: 14).frame(height: 20)
                Rectangle().fill(Palette.line).frame(width: 1).frame(maxHeight: .infinity)
            }
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    switch row {
                    case .prompt(let width): line(width, height: 9, opacity: 1).frame(height: 20)
                    case .text(let width): line(width, height: 7, opacity: 0.6)
                    case .tool(let width):
                        HStack(spacing: 6) {
                            bar(height: 7, opacity: 0.6).frame(width: 7)
                            line(width, height: 7, opacity: 0.42)
                        }
                    }
                }
            }
            .padding(.bottom, Space.s)
        }
        // As tall as its rows: the line down the edge would otherwise take all the room there is.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func bar(height: CGFloat, opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: height / 2).fill(Palette.line.opacity(opacity)).frame(height: height)
    }

    /// A bar that takes `fraction` of the width it is offered.
    private func line(_ fraction: CGFloat, height: CGFloat, opacity: Double) -> some View {
        Color.clear.frame(height: height).frame(maxWidth: 620)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    bar(height: height, opacity: opacity).frame(width: geometry.size.width * fraction)
                }
            }
    }
}
