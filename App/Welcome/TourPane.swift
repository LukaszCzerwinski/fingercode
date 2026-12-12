import DesignSystem
import FingerCodeCore
import SwiftUI

/// The short tour shown in the Welcome window the first time, and again from Help: how work with agents
/// is laid out here, in four steps.
struct TourPane: View {
    static let seenKey = "hasSeenTour"

    let finish: () -> Void
    @State private var step = 0

    private struct Step {
        let symbol: String
        let title: String
        let text: String
        let keys: String?
    }

    private static let steps = [
        Step(
            symbol: "list.bullet.rectangle",
            title: "Agents beside your files",
            text: "Every Claude Code session of a project is a row: what it was asked, whether it works, waits "
                + "for you or is done, and how full its context is. Open one to read it as numbered steps, or "
                + "switch to its terminal.",
            keys: "⌘T new session"),
        Step(
            symbol: "arrow.triangle.branch",
            title: "Hand a task to another agent",
            text: "Delegate starts a second session on a task, in a git work tree of its own if you like, so two "
                + "agents never edit the same files. When it is done, hand its result back or open a pull request.",
            keys: "⇧⌘D delegate"),
        Step(
            symbol: "number",
            title: "Point at any reply",
            text: "Type # in a prompt to refer to a specific reply of any session, in this project or a linked "
                + "one. Type @ to add files. The session gets the exact text you pointed at.",
            keys: "⌘L write a prompt"),
        Step(
            symbol: "gauge.with.dots.needle.33percent",
            title: "Context and limits in view",
            text: "The status bar shows the active session's context window and your 5-hour limit. Changes a "
                + "session wants to make appear in the editor as a diff for you to accept.",
            keys: "⇧⌘P every command"),
    ]

    var body: some View {
        let current = Self.steps[step]
        VStack(alignment: .leading, spacing: 0) {
            Text("HOW IT WORKS · \(step + 1) OF \(Self.steps.count)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(Palette.inkTertiary)
            Image(systemName: current.symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Palette.accent)
                .frame(height: 40, alignment: .leading)
                .padding(.top, Space.xl)
            Text(current.title)
                .font(.fcTitle)
                .foregroundStyle(Palette.ink)
                .padding(.top, Space.m)
            Text(current.text)
                .font(.system(size: 14))
                .lineSpacing(3)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Space.s)
            if let keys = current.keys {
                Text(keys)
                    .font(.fcCode)
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, 4)
                    .background(Palette.raised, in: .rect(cornerRadius: Radius.control))
                    .padding(.top, Space.l)
            }
            Spacer(minLength: Space.l)
            HStack(spacing: Space.s) {
                HStack(spacing: 5) {
                    ForEach(Self.steps.indices, id: \.self) { index in
                        Capsule().fill(index == step ? Palette.accent : Palette.line)
                            .frame(width: index == step ? 18 : 6, height: 6)
                    }
                }
                .accessibilityHidden(true)
                Spacer()
                Button("Skip") { finish() }
                    .buttonStyle(QuietButtonStyle())
                if step > 0 {
                    Button("Back") { step -= 1 }
                        .buttonStyle(QuietButtonStyle())
                }
                Button(step == Self.steps.count - 1 ? "Start" : "Next") {
                    if step == Self.steps.count - 1 { finish() } else { step += 1 }
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityLabel(step == Self.steps.count - 1 ? "Finish the tour" : "Next step of the tour")
            }
        }
        .padding(Space.xl + Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tour, step \(step + 1) of \(Self.steps.count): \(current.title)")
    }
}
