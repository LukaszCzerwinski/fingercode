import AppKit
import CoreText

/// The editor typeface: JetBrains Mono, bundled under the SIL Open Font License 1.1, in two cuts: NL (every
/// character drawn on its own) and the one with ligatures, which draws pairs such as `->` and `!=` as one
/// shape. Both have the same advance widths, so columns do not move when one is swapped for the other.
/// Falls back to the system monospaced font if the bundled files cannot be registered.
@MainActor
public enum EditorFont {
    private static var isRegistered = false

    private static func registerIfNeeded() {
        guard !isRegistered else { return }
        isRegistered = true
        let urls = Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        for url in urls {
            // Fails harmlessly when the font is already registered (for example, installed by the user).
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    public static func regular(size: CGFloat, ligatures: Bool = false) -> NSFont {
        registerIfNeeded()
        return NSFont(name: ligatures ? "JetBrainsMono-Regular" : "JetBrainsMonoNL-Regular", size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    public static func italic(size: CGFloat, ligatures: Bool = false) -> NSFont {
        registerIfNeeded()
        return NSFont(name: ligatures ? "JetBrainsMono-Italic" : "JetBrainsMonoNL-Italic", size: size)
            ?? regular(size: size, ligatures: ligatures)
    }
}
