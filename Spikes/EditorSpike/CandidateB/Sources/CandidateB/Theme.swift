import AppKit

/// Our own palette. With candidate B the mapping from tree-sitter capture names to colours is entirely ours.
@MainActor
struct SpikeTheme {
    /// Identity used to notice a theme switch without comparing every colour.
    var id = "nord-dark"
    var font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    var text = hex(0xD8DEE9)
    var background = hex(0x1E222A)
    var lineHighlight = hex(0x2A2F3A)
    var selection = hex(0x3B4252)
    var insertionPoint = hex(0xECEFF4)
    var gutterText = hex(0x616E88)
    var gutterCurrentLine = hex(0xD8DEE9)
    var captures: [String: NSColor] = [
        "keyword": hex(0xB48EAD),
        "string": hex(0xA3BE8C),
        "comment": hex(0x616E88),
        "type": hex(0x8FBCBB),
        "function": hex(0x88C0D0),
        "method": hex(0x88C0D0),
        "constructor": hex(0x8FBCBB),
        "number": hex(0xD08770),
        "float": hex(0xD08770),
        "boolean": hex(0xD08770),
        "constant": hex(0xD08770),
        "variable": hex(0xD8DEE9),
        "property": hex(0x81A1C1),
        "parameter": hex(0xD8DEE9),
        "operator": hex(0x81A1C1),
        "punctuation": hex(0xABB2BF),
        "attribute": hex(0xD08770),
        "label": hex(0xEBCB8B),
        "tag": hex(0x81A1C1),
        "escape": hex(0xEBCB8B),
        "embedded": hex(0xD8DEE9),
    ]

    static func hex(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    /// "keyword.control.import" falls back to "keyword.control", then "keyword". "variable.builtin" style
    /// refinements can be added to `captures` without touching this function.
    func color(forCapture name: String) -> NSColor? {
        var candidate = Substring(name)
        while true {
            if let color = captures[String(candidate)] { return color }
            guard let dot = candidate.lastIndex(of: ".") else { return nil }
            candidate = candidate[..<dot]
        }
    }
}
