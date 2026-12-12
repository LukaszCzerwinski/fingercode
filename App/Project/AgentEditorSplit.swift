import DesignSystem
import FingerCodeCore
import SwiftUI

/// The agents panel and, at the window's edge, the editor with its terminals. The divider between them
/// drags freely; taken far enough the editor slides out under the window's edge and is put away, a
/// dimmed strip of it left in view. A click on the strip, or dragging it, brings the editor back to the
/// width it had.
///
/// The editor never overlaps the panel: past the point where it would get too narrow it keeps its width
/// and its far side leaves the window, so nothing in it is laid out again while it moves.
struct AgentEditorSplit<Agents: View, Editor: View>: View {
    @Environment(ProjectModel.self) private var project
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the divider is being dragged to.
    @State private var dragged: CGFloat?
    /// Where the divider was when the drag began.
    @State private var dragOrigin: CGFloat?
    @ViewBuilder let agents: Agents
    @ViewBuilder let editor: Editor

    private var motion: Animation? { reduceMotion ? nil : .snappy(duration: 0.3) }

    private func split(in total: CGFloat) -> PanelSplit {
        let panels = project.sessions.panels
        return PanelSplit(
            total: total, agentWidth: panels.agentWidth.map { CGFloat($0) }, isTucked: panels.agentFirst,
            dragged: dragged)
    }

    var body: some View {
        GeometryReader { geometry in
            let split = split(in: geometry.size.width)
            HStack(spacing: 0) {
                agents
                    .frame(width: split.shownWidth)
                    .frame(maxHeight: .infinity)
                Rectangle().fill(Palette.line).frame(width: PanelSplit.divider)
                editor
                    .frame(width: split.editorWidth)
                    .frame(maxHeight: .infinity)
                    // Out of reach while any of it is out of view: what shows is a handle, not an editor.
                    .allowsHitTesting(split.cover == 0)
                    .overlay { EditorCover(cover: split.cover, isResting: dragged == nil, restore: restore) }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
            .clipped()
            .overlay(alignment: .leading) {
                SplitHandle(isDragging: dragged != nil)
                    .offset(x: split.shownWidth - (SplitHandle.width - PanelSplit.divider) / 2)
                    .gesture(drag(in: geometry.size.width))
                    .onTapGesture(count: 2, perform: resetWidth)
            }
        }
        .frame(minWidth: PanelSplit.agentMinimum + PanelSplit.divider + PanelSplit.editorMinimum)
        // Put away or brought back from a menu, a shortcut, or because something was opened in it.
        .animation(motion, value: project.sessions.panels.agentFirst)
        .onChange(of: project.sessions.panels.agentFirst) { _, isTucked in
            if isTucked { project.focusActiveSession() }
        }
    }

    private func drag(in total: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let origin = dragOrigin ?? split(in: total).shownWidth
                dragOrigin = origin
                dragged = origin + value.translation.width
            }
            .onEnded { _ in
                var settled = split(in: total)
                settled.endDrag()
                dragOrigin = nil
                withAnimation(motion) {
                    dragged = nil
                    project.sessions.panels.agentWidth = Double(settled.agentWidth)
                    project.sessions.panels.agentFirst = settled.isTucked
                }
            }
    }

    private func restore() {
        withAnimation(motion) { project.sessions.panels.agentFirst = false }
    }

    /// A double click on the divider: back to the usual width, the editor beside the panel.
    private func resetWidth() {
        withAnimation(motion) {
            project.sessions.panels.agentWidth = nil
            project.sessions.panels.agentFirst = false
        }
    }
}

/// The grip on the divider: wider than the line it sits on, and it says so with the pointer.
private struct SplitHandle: View {
    static let width: CGFloat = 9
    let isDragging: Bool
    @State private var isHovered = false

    var body: some View {
        Rectangle()
            .fill(Palette.accent.opacity(isDragging ? 0.9 : (isHovered ? 0.55 : 0)))
            .frame(width: isDragging || isHovered ? 2 : PanelSplit.divider)
            .frame(width: Self.width)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .pointerStyle(.columnResize)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .accessibilityLabel("Divider between the agents panel and the editor")
            .accessibilityHint("Drag to resize. Dragged to the window's edge, the editor is put away.")
    }
}

/// What lies over an editor that is partly or wholly out of view: a shade that deepens as it goes, the
/// agents panel's shadow along its edge, and once it is put away the button that brings it back.
private struct EditorCover: View {
    @Environment(\.colorScheme) private var colorScheme
    let cover: CGFloat
    /// Not being dragged: the strip that shows is a button.
    let isResting: Bool
    let restore: () -> Void
    @State private var isHovered = false

    private var shade: Double {
        let deepest = colorScheme == .dark ? 0.55 : 0.24
        return deepest * Double(cover) * (isHovered && isResting ? 0.45 : 1)
    }

    var body: some View {
        if cover > 0 {
            ZStack(alignment: .leading) {
                Color.black.opacity(shade)
                LinearGradient(
                    colors: [.black.opacity(0.3 * min(1, Double(cover) * 3)), .clear], startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 12)
                if cover == 1, isResting {
                    Button(action: restore) {
                        EditorEdgeLabel(isHovered: isHovered)
                            .frame(width: PanelSplit.peek - PanelSplit.divider)
                            .frame(maxHeight: .infinity)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .onHover { isHovered = $0 }
                    .help("Show the editor beside the agents (⇧⌘C)")
                    .accessibilityLabel("Show the editor")
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .allowsHitTesting(cover == 1 && isResting)
        }
    }
}

/// What the strip of a put-away editor says: which way it comes back, and what it is. On a plate of
/// its own, so it reads over whatever part of the editor shows behind it.
private struct EditorEdgeLabel: View {
    let isHovered: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "chevron.left")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isHovered ? Palette.accent : Palette.ink)
                .frame(width: 24, height: 20)
            Text("EDITOR")
                .font(.code(size: 10))
                .tracking(1.6)
                .foregroundStyle(isHovered ? Palette.ink : Palette.inkSecondary)
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .frame(width: 24, height: 56)
        }
        .padding(.vertical, 6)
        .background(Palette.raised, in: .rect(cornerRadius: Radius.control))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.control)
                .strokeBorder(isHovered ? Palette.accent.opacity(0.7) : Palette.line)
        )
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        .accessibilityHidden(true)
    }
}
