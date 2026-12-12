import DesignSystem
import FingerCodeCore
import SwiftUI

/// The status bar's Scripts item: the scripts of every `package.json` of the project and of its workspace,
/// each started, started again or stopped with one click, running in a terminal tab of its own.
struct ScriptsStatusItem: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @State private var isOpen = false

    private var runningCount: Int {
        project.scriptPackages.reduce(0) { count, package in
            count
                + package.scripts.scripts.count {
                    project.sessions.scriptTab($0, of: package.scripts)?.isRunning == true
                }
        }
    }

    var body: some View {
        // A stack rather than a group: it exists even while there is nothing to show, so the tasks that
        // look for package.json run.
        ZStack {
            if !project.scriptPackages.isEmpty {
                Button {
                    isOpen.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill").font(.system(size: 8))
                        Text(runningCount > 0 ? "Scripts  \(runningCount) running" : "Scripts")
                    }
                    .foregroundStyle(runningCount > 0 ? Palette.success : Palette.inkSecondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Run the scripts of package.json, here and in the workspace's other folders")
                .accessibilityLabel("Scripts")
                .popover(isPresented: $isOpen, arrowEdge: .top) { ScriptsPopover() }
            }
        }
        .task(id: isOpen) { await project.refreshScripts() }
        .task(id: project.gitStatus?.entries.count) { await project.refreshScripts() }
        .task(id: app.linkedFolders(of: project.root)) { await project.refreshScripts() }
    }
}

private struct ScriptsPopover: View {
    @Environment(ProjectModel.self) private var project
    @State private var filter = ""
    @FocusState private var filterIsFocused: Bool

    private var shown: [(package: ScriptPackage, scripts: [PackageScripts.Script])] {
        let words = filter.lowercased().split(separator: " ")
        return project.scriptPackages.compactMap { package in
            let scripts = package.scripts.scripts.filter { script in
                let text = "\(package.title) \(script.name) \(script.command)".lowercased()
                return words.allSatisfy { text.contains($0) }
            }
            return scripts.isEmpty ? nil : (package, scripts)
        }
    }

    var body: some View {
        let total = project.scriptPackages.reduce(0) { $0 + $1.scripts.scripts.count }
        let packages = project.scriptPackages.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s) {
                Text("Scripts").font(.fcHeading).foregroundStyle(Palette.ink)
                Text(
                    "\(total) in \(packages) \(packages == 1 ? "package" : "packages")"
                )
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
                Spacer()
                if total > 8 {
                    TextField("Filter scripts", text: $filter, prompt: Text("Filter"))
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 150)
                        .focused($filterIsFocused)
                        .accessibilityLabel("Filter scripts")
                }
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            Rectangle().fill(Palette.line).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(shown, id: \.package.id) { group in
                        Section {
                            // The same name may be in several packages: the key tells them apart.
                            ForEach(group.scripts, id: \.name) { script in
                                ScriptRow(
                                    script: script, scripts: group.package.scripts,
                                    place: project.scriptPackages.count > 1 ? group.package.title : nil
                                )
                                .id(group.package.scripts.key(for: script))
                            }
                        } header: {
                            header(group.package)
                        }
                    }
                    if shown.isEmpty {
                        Text("No script matches “\(filter)”.")
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkSecondary)
                            .padding(Space.m)
                    }
                }
                .padding(.bottom, 4)
            }
            .frame(maxHeight: 420)
        }
        .frame(width: 460)
        .background(Palette.surface)
        .onAppear { filterIsFocused = total > 8 }
    }

    private func header(_ package: ScriptPackage) -> some View {
        HStack(spacing: Space.s) {
            ProjectTagMark(tag: project.app.tag(for: package.project), size: 7)
            Text(package.title).font(.fcCaption.weight(.semibold)).foregroundStyle(Palette.inkSecondary).lineLimit(1)
                .truncationMode(.head)
            Spacer()
            Text(package.scripts.manager.rawValue).font(.code(size: 10)).foregroundStyle(Palette.inkTertiary)
            Button {
                project.open(package.scripts.folder.appendingPathComponent("package.json"))
            } label: {
                Image(systemName: "doc.text").font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.inkTertiary)
            .help("Open this package.json")
            .accessibilityLabel("Open package.json of \(package.title)")
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 5)
        .background(Palette.raised)
        .accessibilityElement(children: .contain)
    }
}

/// One script: its state, what it runs, and Run, Restart, Stop and Show.
struct ScriptRow: View {
    @Environment(ProjectModel.self) private var project
    let script: PackageScripts.Script
    let scripts: PackageScripts
    /// The package's name, said after the script's when there are several packages.
    var place: String?

    var body: some View {
        let sessions = project.sessions
        let spoken = script.name + (place.map { " in \($0)" } ?? "")
        let tab = sessions.scriptTab(script, of: scripts)
        let isRunning = tab?.isRunning == true
        HStack(spacing: Space.s) {
            StatusDot(isRunning ? Palette.success : Palette.line, isPulsing: isRunning)
            VStack(alignment: .leading, spacing: 1) {
                Text(script.name).font(.fcCode).foregroundStyle(Palette.ink).lineLimit(1)
                Text(script.command)
                    .font(.code(size: 10.5))
                    .foregroundStyle(Palette.inkTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: Space.s)
            if tab != nil {
                Button("Show") { sessions.show(script, of: scripts) }
                    .help("Show its output in the terminal")
                    .accessibilityLabel("Show output of \(spoken)")
            }
            if isRunning {
                Button("Stop") { sessions.stop(script, of: scripts) }
                    .accessibilityLabel("Stop \(spoken)")
            }
            Button(isRunning ? "Restart" : "Run") { sessions.run(script, of: scripts) }
                .accessibilityLabel("\(isRunning ? "Restart" : "Run") \(spoken)")
        }
        .buttonStyle(QuietButtonStyle())
        .controlSize(.small)
        .padding(.horizontal, Space.m)
        .padding(.vertical, 5)
    }
}
