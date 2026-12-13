import AppKit
import DesignSystem
import EditorKit
import FingerCodeCore
import SwiftUI

extension Font {
    /// The editor typeface, for code shown outside the editor.
    @MainActor static func code(size: CGFloat = 12.5) -> Font { Font(EditorFont.regular(size: size) as CTFont) }
}

/// How Markdown is set: compact inside a step of a session, roomy for a document being read.
enum MarkdownStyle {
    case reply, document

    var body: Font { self == .document ? .system(size: 14.5) : .fcBody }
    var lineSpacing: CGFloat { self == .document ? 5.5 : 3 }
    var blockSpacing: CGFloat { self == .document ? 14 : 8 }
    var codeSize: CGFloat { self == .document ? 13 : 12 }

    func headingSize(_ level: Int) -> CGFloat {
        switch (self, level) {
        case (.document, 1): 28
        case (.document, 2): 21
        case (.document, 3): 17
        case (.document, _): 15
        case (.reply, 1): 17
        case (.reply, 2): 15
        case (.reply, _): 13
        }
    }
}

/// Markdown as views: prose through the system's inline Markdown, and code blocks, tables and images as
/// views of their own.
/// Replies already parsed. A step that is still being written is evaluated again on every append; the
/// parts of it that are complete are then looked up rather than parsed again.
private enum ParsedMarkdown {
    private final class Entry {
        let blocks: [MarkdownBlock]
        init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
    }

    private nonisolated(unsafe) static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 600
        return cache
    }()

    static func blocks(of markdown: String) -> [MarkdownBlock] {
        let key = markdown as NSString
        if let entry = cache.object(forKey: key) { return entry.blocks }
        let blocks = MarkdownBlock.parse(markdown)
        cache.setObject(Entry(blocks), forKey: key)
        return blocks
    }
}

struct MarkdownView: View {
    let blocks: [MarkdownBlock]
    var style = MarkdownStyle.reply
    /// The folder relative image paths are read from.
    var baseURL: URL?
    @Environment(ProjectModel.self) private var project
    @Environment(\.searchHighlight) private var searchHighlight

    init(_ markdown: String) {
        blocks = ParsedMarkdown.blocks(of: markdown)
    }

    init(blocks: [MarkdownBlock], style: MarkdownStyle, baseURL: URL?) {
        self.blocks = blocks
        self.style = style
        self.baseURL = baseURL
    }

    var body: some View {
        Group {
            if style == .document {
                // A document can be thousands of blocks; only those on screen are built.
                LazyVStack(alignment: .leading, spacing: style.blockSpacing) { content }
            } else {
                VStack(alignment: .leading, spacing: style.blockSpacing) { content }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var content: some View {
        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
            view(for: block)
        }
    }

    private func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var result = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        // Inline code in the code face, tinted, so identifiers stand out from prose.
        for run in result.runs where run.inlinePresentationIntent?.contains(.code) ?? false {
            result[run.range].font = .code(size: style.codeSize)
            result[run.range].foregroundColor = Palette.accent
            // A file of this project named in code becomes a link that opens it in the editor.
            if let link = FileLinks.link(for: String(result[run.range].characters), root: project.root) {
                result[run.range].link = link
                result[run.range].underlineStyle = .single
            }
        }
        return result.highlighting(searchHighlight)
    }

    private func prose(_ text: String) -> some View {
        Text(inline(text))
            .font(style.body)
            .lineSpacing(style.lineSpacing)
            .foregroundStyle(Palette.ink)
            .textSelection(.enabled)
            // Its full height whatever it is offered: a text given less shortens a line to "…".
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let text): prose(text)
        case .heading(let level, let text): heading(level, text)
        case .listItem(let marker, let indent, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .font(style.body)
                    .monospacedDigit()
                    .foregroundStyle(marker == "☑" ? Palette.success : Palette.inkTertiary)
                    .fixedSize()
                prose(text)
            }
            .padding(.leading, CGFloat(min(indent, 12)) * 6)
            .padding(.top, style == .document ? -6 : 0)
        case .quote(let text):
            Text(inline(text))
                .font(style.body)
                .lineSpacing(style.lineSpacing)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, Space.m)
                .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 2) }
                .textSelection(.enabled)
        case .code(let language, let text):
            CodeBlock(language: language, text: text)
        case .rule:
            Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 4)
        case .table(let header, let rows): table(header, rows)
        case .image(let alt, let source): MarkdownImage(alt: alt, source: source, baseURL: baseURL)
        }
    }

    @ViewBuilder
    private func heading(_ level: Int, _ text: String) -> some View {
        let title = Text(inline(text))
            .font(.system(size: style.headingSize(level), weight: level <= 2 ? .bold : .semibold))
            .foregroundStyle(Palette.ink)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        if style == .document, level <= 2 {
            // The two top levels divide the page.
            VStack(alignment: .leading, spacing: 7) {
                title
                Rectangle().fill(Palette.line).frame(height: 1)
            }
            .padding(.top, level == 1 ? 6 : 12)
        } else {
            title.padding(.top, style == .document ? 8 : 4)
        }
    }

    private func table(_ header: [String], _ rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { _, cell in
                        Text(inline(cell))
                            .font(style.body.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, Space.m)
                            .padding(.vertical, 6)
                    }
                }
                .background(Palette.surface)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    Rectangle().fill(Palette.line).frame(height: 1)
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(inline(cell))
                                .font(style.body)
                                .foregroundStyle(Palette.ink)
                                .textSelection(.enabled)
                                .padding(.horizontal, Space.m)
                                .padding(.vertical, 6)
                        }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
            .clipShape(.rect(cornerRadius: Radius.control))
        }
    }
}

/// An image of a Markdown document: a file beside it, or a picture from the web shown only as its link
/// (nothing is fetched just because a document was opened).
private struct MarkdownImage: View {
    let alt: String
    let source: String
    let baseURL: URL?

    private var file: URL? {
        guard !source.contains("://"), let baseURL else { return nil }
        let path = source.removingPercentEncoding ?? source
        return path.hasPrefix("/") ? URL(fileURLWithPath: path) : baseURL.appendingPathComponent(path)
    }

    var body: some View {
        if let file, let image = NSImage(contentsOf: file) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: min(image.size.width, 720), alignment: .leading)
                .clipShape(.rect(cornerRadius: Radius.control))
                .accessibilityLabel(alt.isEmpty ? "Image" : alt)
        } else {
            HStack(spacing: 6) {
                Image(systemName: "photo").foregroundStyle(Palette.inkTertiary)
                if let url = URL(string: source), source.contains("://") {
                    Link(alt.isEmpty ? source : alt, destination: url)
                } else {
                    Text("\(alt.isEmpty ? "Image" : alt): \(source) was not found").foregroundStyle(
                        Palette.inkSecondary)
                }
            }
            .font(.fcCaption)
        }
    }
}

/// Which pieces of inline code name files that exist. Checked on disk, remembered briefly: the same
/// names are asked about on every redraw.
@MainActor
enum FileLinks {
    private static var known: [String: (checked: Date, link: URL?)] = [:]

    static func link(for text: String, root: URL) -> URL? {
        guard let reference = FileReference(text) else { return nil }
        let key = root.path + "\n" + text
        if let entry = known[key], entry.checked.timeIntervalSinceNow > -10 { return entry.link }
        let file = reference.url(relativeTo: root)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory)
        let link =
            exists && !isDirectory.boolValue
            ? FileReference.link(to: file, line: reference.line, column: reference.column) : nil
        if known.count > 4000 { known.removeAll() }
        known[key] = (Date(), link)
        return link
    }
}

/// A fenced code block with its language and a copy action.
struct CodeBlock: View {
    let language: String?
    let text: String
    @State private var didCopy = false
    @State private var spans: [SnippetHighlighter.Span] = []
    @Environment(\.searchHighlight) private var searchHighlight
    @Environment(\.colorScheme) private var colorScheme

    /// The code with syntax colours, then search matches marked on top.
    private var styled: AttributedString {
        let attributed = NSMutableAttributedString(string: text)
        for span in spans where NSMaxRange(span.range) <= attributed.length {
            attributed.addAttribute(.foregroundColor, value: span.color, range: span.range)
        }
        return AttributedString(attributed).highlighting(searchHighlight)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "text").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                Spacer()
                Button(didCopy ? "Copied" : "Copy") {
                    Pasteboard.copy(text)
                    didCopy = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        didCopy = false
                    }
                }
                .buttonStyle(.plain)
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
                .focusEffectDisabled()
            }
            .padding(.horizontal, Space.m)
            .frame(height: 26)
            Rectangle().fill(Palette.line).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(styled)
                    .font(.code())
                    .lineSpacing(3)
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .padding(Space.m)
                    .fixedSize(horizontal: true, vertical: true)
            }
        }
        .background(Palette.surface, in: .rect(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
        .task(id: colorScheme) {
            spans = SnippetHighlighter.spans(
                in: text, fence: language, variant: colorScheme == .dark ? .dark : .light)
        }
    }
}
