import DesignSystem
import SearchKit
import SwiftUI

/// Search and replace across the project, in the sidebar.
struct ProjectSearchView: View {
    @Environment(ProjectModel.self) private var project
    @FocusState private var isFocused: Bool
    @State private var isConfirmingReplace = false
    @State private var collapsed: Set<String> = []

    var body: some View {
        @Bindable var search = project.sidebar.search
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: 4) {
                    TextField("Search", text: $search.text, prompt: Text("Search in project"))
                        .textFieldStyle(.roundedBorder)
                        .font(.fcBody)
                        .focused($isFocused)
                        .onSubmit { search.schedule(in: project, immediately: true) }
                    toggle("Aa", "Match case", $search.isCaseSensitive)
                    toggle("ab", "Whole words", $search.matchesWholeWords)
                    toggle(".*", "Regular expression", $search.isRegex)
                }
                HStack(spacing: 4) {
                    TextField("Replace", text: $search.replacement, prompt: Text("Replace with"))
                        .textFieldStyle(.roundedBorder)
                        .font(.fcBody)
                    Button("All") { isConfirmingReplace = true }
                        .buttonStyle(QuietButtonStyle())
                        .disabled(search.files.isEmpty || search.isSearching)
                        .help("Replace every match in every listed file")
                        .accessibilityLabel("Replace all")
                }
                if search.showsOptions {
                    TextField("Include", text: $search.include, prompt: Text("Only in: src/, *.swift"))
                        .textFieldStyle(.roundedBorder)
                        .font(.fcCaption)
                    TextField("Exclude", text: $search.exclude, prompt: Text("Not in: Tests, *.min.js"))
                        .textFieldStyle(.roundedBorder)
                        .font(.fcCaption)
                }
                HStack {
                    Text(search.notice ?? search.status)
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkSecondary)
                        .lineLimit(2)
                    Spacer()
                    Button(search.showsOptions ? "Fewer" : "Filters") { search.showsOptions.toggle() }
                        .buttonStyle(.plain)
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkSecondary)
                }
            }
            .padding(Space.s)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
            results(search)
        }
        .onChange(of: search.query) { search.schedule(in: project) }
        .onChange(of: project.sidebar.searchFocusRequests, initial: true) { isFocused = true }
        .confirmationDialog(
            // An empty replacement deletes the matches; the question says so.
            "\(search.replacement.isEmpty ? "Delete" : "Replace") \(search.matchCount) "
                + "match\(search.matchCount == 1 ? "" : "es") in \(search.files.count) "
                + "file\(search.files.count == 1 ? "" : "s")?",
            isPresented: $isConfirmingReplace
        ) {
            Button(search.replacement.isEmpty ? "Delete Matches" : "Replace All", role: .destructive) {
                Task { await search.replaceAll(in: project) }
            }
        } message: {
            Text("Files are rewritten on disk. Files with unsaved edits are left alone.")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search in project")
    }

    private func results(_ search: ProjectSearchModel) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(search.files) { file in
                    fileHeader(file)
                    if !collapsed.contains(file.path) {
                        ForEach(file.matches) { match in
                            MatchRow(file: file.path, match: match, replacement: search.replacement)
                        }
                    }
                }
            }
            .padding(.vertical, Space.xs)
        }
    }

    private func fileHeader(_ file: ProjectSearchFile) -> some View {
        let name = (file.path as NSString).lastPathComponent
        let folder = (file.path as NSString).deletingLastPathComponent
        let isCollapsed = collapsed.contains(file.path)
        return Button {
            if isCollapsed { collapsed.remove(file.path) } else { collapsed.insert(file.path) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .foregroundStyle(Palette.inkTertiary)
                Text(name).font(.fcBody.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                Text(folder).font(.fcCaption).foregroundStyle(Palette.inkTertiary).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
                Text("\(file.matches.count)").font(.fcCaption).monospacedDigit().foregroundStyle(Palette.inkSecondary)
            }
            .padding(.horizontal, Space.s)
            .frame(height: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("\(file.path), \(file.matches.count) matches")
    }

    private func toggle(_ label: String, _ help: String, _ isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(label)
                .font(.code(size: 11))
                .foregroundStyle(isOn.wrappedValue ? Palette.onAccent : Palette.inkSecondary)
                .frame(width: 24, height: 22)
                .background(isOn.wrappedValue ? Palette.accent : Palette.raised, in: .rect(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }
}

/// One matching line: its number, and the line with the match marked. With a replacement typed, the
/// match is struck through and followed by what will take its place.
private struct MatchRow: View {
    @Environment(ProjectModel.self) private var project
    let file: String
    let match: ProjectSearchMatch
    let replacement: String
    @State private var isHovered = false

    private var line: AttributedString {
        let preview = match.preview as NSString
        let range = match.previewRange
        guard NSMaxRange(range) <= preview.length else { return AttributedString(match.preview) }
        // The sidebar is narrow: keep only as much of the line before the match as leaves the match in view.
        let lead = preview.substring(to: range.location)
        var before = AttributedString(lead.count > 22 ? "…" + lead.suffix(21) : lead)
        before.foregroundColor = Palette.inkSecondary
        var found = AttributedString(preview.substring(with: range))
        found.foregroundColor = Palette.ink
        found.backgroundColor = Palette.accent.opacity(0.3)
        var after = AttributedString(preview.substring(from: NSMaxRange(range)))
        after.foregroundColor = Palette.inkSecondary
        guard !replacement.isEmpty else { return before + found + after }
        found.strikethroughStyle = .single
        found.backgroundColor = Palette.error.opacity(0.22)
        var new = AttributedString(replacement)
        new.foregroundColor = Palette.ink
        new.backgroundColor = Palette.success.opacity(0.25)
        return before + found + new + after
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(match.line)")
                .font(.code(size: 10))
                .foregroundStyle(Palette.inkTertiary)
                .frame(width: 34, alignment: .trailing)
            Text(line).font(.code(size: 11.5)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.trailing, Space.s)
        .frame(height: 20)
        .background(isHovered ? Palette.raised.opacity(0.6) : .clear)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture { open() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Line \(match.line): \(match.preview)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
    }

    private func open() {
        project.open(project.root.appendingPathComponent(file), line: match.line, column: match.column)
    }
}
