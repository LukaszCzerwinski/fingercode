import DesignSystem
import LanguageServerKit
import SwiftUI

/// Errors and warnings reported by language servers for the open files; a click lists them.
struct ProblemsStatusItem: View {
    @Environment(ProjectModel.self) private var project
    @State private var isListing = false

    var body: some View {
        let languages = project.languages
        if let document = project.activeDocument,
            let problem = languages.problem(in: document.url, line: document.cursorLine)
        {
            Text(problem.message)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(problem.severity == .error ? Palette.error : Palette.warning)
                .frame(maxWidth: 420, alignment: .trailing)
                .help(problem.message)
                .accessibilityLabel("Problem on this line: \(problem.message)")
        }
        if !languages.runningServers.isEmpty {
            Button {
                isListing.toggle()
            } label: {
                HStack(spacing: 6) {
                    count(languages.errorCount, symbol: "xmark.circle", tint: Palette.error)
                    count(languages.warningCount, symbol: "exclamationmark.triangle", tint: Palette.warning)
                }
            }
            .buttonStyle(.plain)
            .help("Problems from \(languages.runningServers.joined(separator: ", "))")
            .accessibilityLabel("\(languages.errorCount) errors, \(languages.warningCount) warnings")
            .popover(isPresented: $isListing, arrowEdge: .top) { ProblemsList(isListing: $isListing) }
        }
    }

    private func count(_ value: Int, symbol: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).foregroundStyle(value > 0 ? tint : Palette.inkTertiary)
            Text("\(value)")
        }
    }
}

private struct ProblemsList: View {
    @Environment(ProjectModel.self) private var project
    @Binding var isListing: Bool

    var body: some View {
        let problems = project.languages.problems
        VStack(alignment: .leading, spacing: 0) {
            if problems.isEmpty {
                Text("No problems in the open files.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(Space.l)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(problems) { problem in row(problem) }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .frame(width: 520)
        .background(Palette.surface)
    }

    private func row(_ problem: LanguageServices.Problem) -> some View {
        let diagnostic = problem.diagnostic
        let line = diagnostic.start.line + 1
        return Button {
            isListing = false
            project.open(problem.url, line: line, column: diagnostic.start.character + 1)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Image(systemName: diagnostic.severity == .error ? "xmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(diagnostic.severity == .error ? Palette.error : Palette.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text(diagnostic.message).font(.fcBody).foregroundStyle(Palette.ink).lineLimit(3)
                    Text("\(problem.url.lastPathComponent):\(line)")
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(diagnostic.message), \(problem.url.lastPathComponent) line \(line)")
    }
}
