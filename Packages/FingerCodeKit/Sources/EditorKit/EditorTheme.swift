import AppKit

/// Colours and font for the code editor. The mapping from tree-sitter capture names to colours is ours,
/// so the editor, and later the conversation view's code blocks, share one syntax palette.
public struct EditorTheme: Sendable, Equatable {
    public enum Variant: String, Sendable { case light, dark }

    public let variant: Variant
    public var fontSize: CGFloat
    /// Whether pairs such as `->` and `!=` are drawn as one shape.
    public var ligatures: Bool

    public init(variant: Variant, fontSize: CGFloat = 14, ligatures: Bool = false) {
        self.variant = variant
        self.fontSize = fontSize
        self.ligatures = ligatures
    }

    @MainActor var font: NSFont { EditorFont.regular(size: fontSize, ligatures: ligatures) }
    @MainActor var commentFont: NSFont { EditorFont.italic(size: fontSize, ligatures: ligatures) }

    private func pick(_ light: UInt32, _ dark: UInt32) -> NSColor {
        let value = variant == .dark ? dark : light
        return NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    var text: NSColor { pick(0x1E1B19, 0xECE7E1) }
    var background: NSColor { pick(0xFBFAF8, 0x191718) }
    var lineHighlight: NSColor { pick(0xF1EEE8, 0x211F20) }
    var selection: NSColor { pick(0xE9D9B4, 0x4A3D22) }
    var insertionPoint: NSColor { pick(0x8A5F0C, 0xD8A343) }
    var gutterText: NSColor { pick(0xA39C95, 0x5F5955) }
    var gutterCurrentLine: NSColor { pick(0x1E1B19, 0xECE7E1) }
    var changeAdded: NSColor { pick(0x3E8E5A, 0x5FB37C) }
    var changeModified: NSColor { pick(0xB98518, 0xD9A441) }
    var changeRemoved: NSColor { pick(0xC2503F, 0xE0705F) }

    /// Outline of a bracket and its partner when the cursor is next to one. Derived from the accent.
    var bracketMatch: NSColor { insertionPoint.withAlphaComponent(variant == .dark ? 0.75 : 0.65) }
    var bracketMatchFill: NSColor { insertionPoint.withAlphaComponent(0.14) }
    /// Background of every search match, and of the one the search is currently on.
    var findMatch: NSColor { insertionPoint.withAlphaComponent(variant == .dark ? 0.24 : 0.2) }
    var findCurrentMatch: NSColor { insertionPoint.withAlphaComponent(variant == .dark ? 0.55 : 0.45) }

    private var captures: [String: NSColor] {
        let comment = pick(0x8C847D, 0x7D756F)
        let keyword = pick(0x8B3FA8, 0xC49BDB)
        let string = pick(0x3F7D2A, 0xA9C77D)
        let constant = pick(0x9A5B00, 0xE0A458)
        let type = pick(0x0F7F74, 0x7CC5C0)
        let function = pick(0x2456B8, 0x82AEE8)
        let property = pick(0x6B5530, 0xD7C7A8)
        let punctuation = pick(0x5F5852, 0xA8A09A)
        return [
            "comment": comment,
            "keyword": keyword, "include": keyword, "conditional": keyword, "repeat": keyword,
            "exception": keyword, "storageclass": keyword,
            // `self`, `this`, `$this`, `parent`. Plain "variable" is left out on purpose: names keep the text colour.
            "variable.builtin": keyword,
            // `%{HTTP_HOST}`, `$uri`, `${HOME}` in configuration files.
            "variable.reference": type,
            "string": string, "character": string, "escape": constant,
            "number": constant, "float": constant, "boolean": constant, "constant": constant,
            "attribute": constant, "label": constant,
            "type": type, "constructor": type, "namespace": type, "module": type,
            "function": function, "method": function, "tag": function,
            "property": property, "field": property,
            "operator": punctuation, "punctuation": punctuation,
            "text.title": function, "text.literal": string, "text.uri": type, "text.reference": type,
            "text.emphasis": text, "text.strong": text,
            "diff.plus": changeAdded, "diff.minus": changeRemoved,
        ]
    }

    /// Resolves once into a lookup the highlighter can use per capture without rebuilding the table.
    func captureColors() -> CaptureColors { CaptureColors(table: captures) }

    struct CaptureColors {
        let table: [String: NSColor]

        /// "keyword.control.import" falls back to "keyword.control", then "keyword".
        func color(for name: String) -> NSColor? {
            var candidate = Substring(name)
            while true {
                if let color = table[String(candidate)] { return color }
                guard let dot = candidate.lastIndex(of: ".") else { return nil }
                candidate = candidate[..<dot]
            }
        }
    }
}
