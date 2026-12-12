import DesignSystem
import GitKit
import SwiftUI

/// The repositories of the workspace, at the top of Changes: the project's own and each workspace folder
/// that is a git repository, with its branch and how much is uncommitted. The chosen one is the
/// repository everything below works in: staging, the commit, stashes and history.
struct RepositoryPicker: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app

    var body: some View {
        let others = project.repositories.statuses
        if !others.isEmpty {
            VStack(spacing: 1) {
                row(folder: nil, name: project.root.lastPathComponent, status: project.gitStatus)
                ForEach(others.keys.sorted { $0.lastPathComponent < $1.lastPathComponent }, id: \.path) { folder in
                    row(folder: folder, name: folder.lastPathComponent, status: others[folder])
                }
            }
            .padding(Space.xs)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Repositories")
        }
    }

    private func row(folder: URL?, name: String, status: GitStatus?) -> some View {
        let isChosen = project.repositories.focus == folder
        let changed = RepositoriesModel.changeCount(in: status)
        return Button {
            project.focusChanges(on: folder)
        } label: {
            HStack(spacing: Space.s) {
                ProjectTagMark(tag: app.tag(for: folder ?? project.root))
                Text(name)
                    .font(.fcBody.weight(isChosen ? .semibold : .regular))
                    .foregroundStyle(isChosen ? Palette.ink : Palette.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let branch = status?.branch {
                    Text(branch).font(.fcCaption).foregroundStyle(Palette.inkTertiary).lineLimit(1)
                } else if status == nil {
                    Text("no repository").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                }
                Spacer(minLength: Space.s)
                if changed > 0 {
                    Text("\(changed)").font(.fcCaption).monospacedDigit().foregroundStyle(Palette.warning)
                }
            }
            .padding(.horizontal, Space.s)
            .frame(height: 24)
            .background(isChosen ? Palette.raised : .clear, in: .rect(cornerRadius: Radius.control))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Work in \(name)'s repository")
        .accessibilityLabel(
            "Repository \(name)\(status?.branch.map { ", branch \($0)" } ?? ""), \(changed) changed"
        )
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
