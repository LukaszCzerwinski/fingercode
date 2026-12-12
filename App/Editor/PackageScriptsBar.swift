import DesignSystem
import FingerCodeCore
import SwiftUI

/// Above an open `package.json`: its scripts, each run from where it is written. The names follow the
/// text as typed; a script runs as the file on disk has it, so unsaved changes are saved first.
struct PackageScriptsBar: View {
    @Environment(ProjectModel.self) private var project
    let document: EditorDocument

    static func applies(to document: EditorDocument) -> Bool { document.url.lastPathComponent == "package.json" }

    private var scripts: PackageScripts? {
        let folder = document.url.deletingLastPathComponent()
        let top = project.scriptFolders.first { folder.standardizedFileURL.path.hasPrefix($0.standardizedFileURL.path) }
        return PackageScripts.read(document.text, in: folder, upTo: top)
    }

    var body: some View {
        if let scripts {
            HStack(spacing: Space.s) {
                Text("SCRIPTS")
                    .font(.code(size: 10))
                    .tracking(1.2)
                    .foregroundStyle(Palette.inkTertiary)
                Text(scripts.manager.rawValue).font(.code(size: 10)).foregroundStyle(Palette.inkTertiary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(scripts.scripts) { chip($0, of: scripts) }
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(.horizontal, Space.m)
            .frame(height: 34)
            .background(Palette.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Scripts of this package.json")
        }
    }

    private func chip(_ script: PackageScripts.Script, of scripts: PackageScripts) -> some View {
        let sessions = project.sessions
        let tab = sessions.scriptTab(script, of: scripts)
        let isRunning = tab?.isRunning == true
        return HStack(spacing: 0) {
            Button {
                Task {
                    if document.isDirty { await document.save() }
                    sessions.run(script, of: scripts)
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isRunning ? "arrow.clockwise" : "play.fill").font(.system(size: 8))
                    Text(script.name).font(.code(size: 11)).lineLimit(1)
                }
                .padding(.leading, 8)
                .padding(.trailing, isRunning ? 5 : 8)
                .frame(height: 22)
                .contentShape(.rect)
            }
            .help("\(isRunning ? "Restart" : "Run"): \(scripts.command(for: script))\n\(script.command)")
            .accessibilityLabel("\(isRunning ? "Restart" : "Run") \(script.name)")
            if isRunning {
                Button {
                    sessions.stop(script, of: scripts)
                } label: {
                    Image(systemName: "stop.fill").font(.system(size: 8)).frame(width: 20, height: 22).contentShape(
                        .rect)
                }
                .help("Stop \(script.name)")
                .accessibilityLabel("Stop \(script.name)")
            }
            if tab != nil {
                Button {
                    sessions.show(script, of: scripts)
                } label: {
                    Image(systemName: "terminal").font(.system(size: 9)).frame(width: 22, height: 22).contentShape(
                        .rect)
                }
                .help("Show its output in the terminal")
                .accessibilityLabel("Show output of \(script.name)")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(isRunning ? Palette.success : Palette.inkSecondary)
        .background(Palette.raised, in: .rect(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
    }
}
