import DesignSystem
import EditorKit
import SwiftUI

/// A change a session wants to make to a file, shown in place of the editors until the user decides.
/// Nothing is written here: on Accept, Claude Code writes the file itself.
struct ProposalPanel: View {
    @Environment(ProjectModel.self) private var project
    let tab: SessionTab
    let proposal: SessionIDE.Proposal
    /// Other proposals queued behind this one.
    let waiting: Int

    private var path: String {
        let full = proposal.request.newFilePath
        let root = project.root.path + "/"
        return full.hasPrefix(root) ? String(full.dropFirst(root.count)) : full
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Palette.line).frame(height: 1)
            if proposal.diff.isEmpty {
                Text("The proposed text is the same as the file on disk.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(Space.xl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                DiffView(diff: proposal.diff)
            }
            Rectangle().fill(Palette.line).frame(height: 1)
            footer
        }
        .background(Palette.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Change proposed by \(tab.title) to \(path)")
    }

    private var header: some View {
        HStack(spacing: Space.s) {
            Text(tab.title)
                .font(.fcCaption)
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Palette.raised, in: .capsule)
            Text(proposal.isNewFile ? "wants to create" : "wants to change")
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
            Text(path).font(.fcCode).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
            Spacer()
            DiffLayoutSwitch()
            Text("+\(proposal.diff.added)").font(.fcCode).foregroundStyle(Palette.success)
            Text("−\(proposal.diff.removed)").font(.fcCode).foregroundStyle(Palette.error)
        }
        .padding(.horizontal, Space.m)
        .frame(height: 40)
        .background(Palette.surface)
    }

    private var footer: some View {
        HStack(spacing: Space.s) {
            Text(
                waiting > 0
                    ? "\(waiting) more waiting. You can also answer in the session's terminal."
                    : "You can also answer in the session's terminal."
            )
            .font(.fcCaption)
            .foregroundStyle(Palette.inkSecondary)
            Spacer()
            Button("Reject") { tab.ide?.decide(proposal, accept: false) }
                .keyboardShortcut(.cancelAction)
            Button("Accept") { tab.ide?.decide(proposal, accept: true) }
                // A written prompt or the commit message keeps ⌘Return for itself.
                .keyboardShortcut(project.commandReturnField == nil ? CommandReturnField.shortcut : nil)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, Space.m)
        .frame(height: 44)
        .background(Palette.surface)
    }
}
