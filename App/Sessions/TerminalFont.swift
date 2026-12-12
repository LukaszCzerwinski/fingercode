import AppKit
import EditorKit

@MainActor
enum TerminalFont {
    /// The editor typeface, falling back to an installed Nerd Font for the icon glyphs that shell
    /// prompts and command-line tools draw from the private-use area.
    @MainActor static var standard: NSFont {
        let size = Preferences.terminalFontSize
        if let cached, cached.pointSize == size { return cached }
        let font = make(size: size)
        cached = font
        return font
    }

    @MainActor private static var cached: NSFont?

    private static func make(size: Double) -> NSFont {
        let base = EditorFont.regular(size: size)
        let families = NSFontManager.shared.availableFontFamilies.filter {
            $0.contains("Nerd Font") || $0.hasSuffix(" NF") || $0.hasSuffix(" NFM")
        }
        // Symbol-only fonts first: they never override ordinary characters.
        let ordered = families.sorted { ($0.contains("Symbols") ? 0 : 1, $0) < ($1.contains("Symbols") ? 0 : 1, $1) }
        guard !ordered.isEmpty else { return base }
        let fallbacks = ordered.prefix(3).map { NSFontDescriptor(fontAttributes: [.family: $0]) }
        let descriptor = base.fontDescriptor.addingAttributes([.cascadeList: fallbacks])
        return NSFont(descriptor: descriptor, size: base.pointSize) ?? base
    }
}
