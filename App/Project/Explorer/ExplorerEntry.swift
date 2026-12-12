import AppKit
import ClaudeBridge
import DesignSystem
import FileSystemKit

/// Which list of the explorer a table shows.
enum ExplorerKind {
    /// The project's own files: selected, renamed, moved and made here.
    case project
    /// The other folders of the workspace, each under its heading. Their files open here and can be dragged
    /// into a prompt; renaming and deleting are left to the folder's own window.
    case workspace
}

/// One line of an explorer list.
enum ExplorerEntry {
    /// A file or folder of `tree`.
    case node(FileTreeModel.Row, tree: FileTreeModel)
    /// The heading of a workspace folder.
    case heading(URL)
    /// What stands under an open workspace folder that shows nothing: "Empty", or why it could not be read.
    case note(String, folder: URL)
    /// The field a new file or folder is being named in.
    case draft(FileTreeModel.Draft, depth: Int)

    /// What tells one line from another when the list changes. A path starts with a slash, so the other
    /// kinds cannot be taken for one.
    var id: String {
        switch self {
        case .node(let row, _): row.node.path
        case .heading(let folder): "heading:" + folder.path
        case .note(_, let folder): "note:" + folder.path
        case .draft(let draft, _): "draft:" + draft.id.uuidString
        }
    }

    /// Lines drawn by a SwiftUI view of their own, kept while they are in the list.
    var isHosted: Bool {
        switch self {
        case .heading, .draft: true
        case .node, .note: false
        }
    }
}

/// Everything a file's line shows, as plain values: a line is drawn again only when one of them changes.
struct ExplorerLook: Equatable {
    var name = ""
    var symbol = "doc"
    var isDirectory = false
    var isExpanded = false
    var isIgnored = false
    /// How far the line is indented, in levels.
    var depth = 0
    var badge: TreeDecorations.Badge?
    var containsChanges = false
    var agentWork: AgentFileActivity.Kind?
    var isRenaming = false
    /// What an assistive client reads for the line.
    var spoken = ""
    var isSelected = false
}

/// What is drawn behind a line.
enum ExplorerFill: Equatable {
    case none
    /// The pointer is over it.
    case hover(CGFloat)
    /// Selected while the list has the keyboard.
    case selectedFocused
    /// Selected while something else has the keyboard, or the file showing in the editor.
    case raised
}

/// The explorer's colours as AppKit colours. Each follows the window's appearance when it is drawn.
@MainActor
enum ExplorerColors {
    static let ink = NSColor(Palette.ink)
    static let inkTertiary = NSColor(Palette.inkTertiary)
    static let inkSecondary = NSColor(Palette.inkSecondary)
    static let accent = NSColor(Palette.accent)
    static let raised = NSColor(Palette.raised)
    static let working = NSColor(Palette.working)

    static func color(of badge: TreeDecorations.Badge) -> NSColor {
        switch badge {
        case .modified, .renamed: accent
        case .added, .untracked: NSColor(Palette.success)
        case .deleted: NSColor(Palette.error)
        case .conflict: NSColor(Palette.needsInput)
        }
    }
}

/// The explorer's symbols, each made once.
@MainActor
enum ExplorerSymbols {
    private static var cache: [String: NSImage] = [:]

    static func image(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSImage? {
        let key = "\(name)|\(size)|\(weight.rawValue)"
        if let known = cache[key] { return known }
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = true
        cache[key] = image
        return image
    }
}

/// The measures of a line, the same as the rest of the explorer uses.
enum ExplorerMetrics {
    static let rowHeight: CGFloat = 24
    static let rowSpacing: CGFloat = 1
    /// The room left and right of every line's background.
    static let inset: CGFloat = Space.s
    static let indent: CGFloat = 14
    static let chevronWidth: CGFloat = 14
    static let iconWidth: CGFloat = 18
    static let gap: CGFloat = 4
    static let corner: CGFloat = 5
}
