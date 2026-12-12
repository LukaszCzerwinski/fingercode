import DesignSystem
import SwiftUI

/// The open-source work FingerCode is built on, each with its licence. The list is generated from the
/// packages linked into the app (`make acknowledgements`).
struct AcknowledgementsView: View {
    struct Entry: Decodable, Identifiable, Hashable {
        let name: String
        let version: String
        let url: String
        let licence: String
        var id: String { name }
    }

    static let entries: [Entry] = {
        guard let url = Bundle.main.url(forResource: "Acknowledgements", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }()

    @State private var selected: Entry.ID?

    private var current: Entry? {
        Self.entries.first { $0.id == selected } ?? Self.entries.first
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Self.entries) { entry in
                        let isSelected = entry.id == current?.id
                        Button {
                            selected = entry.id
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name).font(.fcBody).foregroundStyle(Palette.ink)
                                Text(entry.version).font(.code(size: 10)).foregroundStyle(Palette.inkTertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Space.m)
                            .padding(.vertical, 5)
                            .background(isSelected ? Palette.raised : .clear, in: .rect(cornerRadius: Radius.control))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(entry.name) \(entry.version)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(Space.s)
            }
            .frame(width: 220)
            .background(Palette.surface)
            Rectangle().fill(Palette.line).frame(width: 1)
            if let current {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current.name).font(.fcTitle).foregroundStyle(Palette.ink)
                        if let link = URL(string: current.url), !current.url.isEmpty {
                            Link(current.url, destination: link).font(.fcCaption)
                        }
                    }
                    .padding(Space.l)
                    Rectangle().fill(Palette.line).frame(height: 1)
                    ScrollView {
                        Text(current.licence)
                            .font(.code(size: 11.5))
                            .foregroundStyle(Palette.inkSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Space.l)
                    }
                    .id(current.id)
                }
            } else {
                Text("The list of licences is missing from this build.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 720, minHeight: 460)
        .background(Palette.canvas)
    }
}
