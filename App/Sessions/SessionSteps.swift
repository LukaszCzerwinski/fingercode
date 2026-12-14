import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// A session shown as steps: its conversation, what it is doing now, what it is asking, and the line
/// where the next step is written. Files and pictures dropped anywhere on it go into that line.
struct SessionSteps: View {
    @Environment(ProjectModel.self) private var project
    let session: SessionSummary
    /// The column's height: how much of it a long prompt may take.
    @State private var room: CGFloat = 600

    var body: some View {
        let navigator = project.navigator
        let tab = project.sessions.liveTab(forSession: session.id)
        VStack(spacing: 0) {
            ConversationHeader(session: session)
            if navigator.isSearching { ConversationSearchBar() }
            if let conversation = navigator.conversation {
                NavigatorView(conversation: conversation)
                // The agents of the session itself, not of an agent whose conversation is being read.
                if navigator.agentParent == nil { SubagentStrip(session: session, tab: tab) }
                if let tab {
                    LiveActivityLine(tab: tab)
                    AskDock(tab: tab)
                    ComposerView(tab: tab, room: room)
                }
            } else if let error = navigator.loadError {
                Text(error)
                    .font(.fcBody)
                    .foregroundStyle(Palette.error)
                    .textSelection(.enabled)
                    .padding(Space.xl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                // One loader per session: opening another starts its wait again.
                ConversationLoader().id(session.id)
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            room = $0
        }
        .modifier(PromptDropZone(tab: tab))
    }
}

/// Takes files, pictures and links dropped anywhere on a running session and puts them into its prompt,
/// where the caret was. While something is dragged over it, the whole area says so.
private struct PromptDropZone: ViewModifier {
    @Environment(ProjectModel.self) private var project
    let tab: SessionTab?
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: tab == nil ? [] : [.fileURL, .image, .url], isTargeted: $isTargeted) { providers in
                guard let composer = tab?.composer else { return false }
                let root = project.root.path
                let dropped = ComposerAttachments.Dropped(providers: providers)
                Task {
                    let pieces = await ComposerAttachments.pieces(from: dropped, projectRoot: root)
                    guard !pieces.isEmpty else { return }
                    composer.add(pieces)
                    composer.requestFocus()
                }
                return true
            }
            .overlay {
                if isTargeted || tab?.composer.isFieldDropTarget == true {
                    DropHint().transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: isTargeted || tab?.composer.isFieldDropTarget == true)
    }
}

private struct DropHint: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.panel)
                .fill(Palette.accent.opacity(0.07))
            RoundedRectangle(cornerRadius: Radius.panel)
                .strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            HStack(spacing: Space.s) {
                Image(systemName: "arrow.down.doc").font(.system(size: 12, weight: .medium))
                Text("Drop to add to the prompt").font(.fcHeading)
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, Space.l)
            .frame(height: 34)
            .background(Palette.raised, in: .rect(cornerRadius: Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.accent.opacity(0.6)))
            .shadow(color: .black.opacity(0.2), radius: 10, y: 3)
        }
        .padding(6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
