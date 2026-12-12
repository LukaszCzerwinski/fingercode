import AppKit
import SwiftTerm

/// Terminal colours, matched to the editor so the two panes read as one surface.
public struct TerminalTheme: Sendable, Equatable {
    public enum Variant: String, Sendable { case light, dark }

    public let variant: Variant
    public var fontSize: CGFloat

    public init(variant: Variant, fontSize: CGFloat = 13) {
        self.variant = variant
        self.fontSize = fontSize
    }

    private func pick(_ light: UInt32, _ dark: UInt32) -> UInt32 { variant == .dark ? dark : light }

    private static func color(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    var foreground: NSColor { Self.color(pick(0x1E1B19, 0xECE7E1)) }
    var background: NSColor { Self.color(pick(0xFBFAF8, 0x191718)) }
    var selection: NSColor { Self.color(pick(0xE9D9B4, 0x4A3D22)) }
    var caret: NSColor { Self.color(pick(0x8A5F0C, 0xD8A343)) }

    /// The 16 ANSI colours: black, red, green, yellow, blue, magenta, cyan, white, then the bright set.
    var ansi: [UInt32] {
        variant == .dark
            ? [
                0x2A2726, 0xE06C6C, 0xA9C77D, 0xE0A458, 0x82AEE8, 0xC49BDB, 0x7CC5C0, 0xCFC8C1,
                0x6B645F, 0xF08A8A, 0xBFDB95, 0xF0BD78, 0xA3C5F2, 0xD8B6EA, 0x9ADAD5, 0xF5F1EC,
            ]
            : [
                0x1E1B19, 0xB3362F, 0x3F7D2A, 0x9A5B00, 0x2456B8, 0x8B3FA8, 0x0F7F74, 0xB5ADA5,
                0x6F6862, 0xCC4A42, 0x4F9436, 0xB57210, 0x3A6FD6, 0xA455C2, 0x189A8D, 0xFBFAF8,
            ]
    }

    @MainActor func apply(to view: TerminalView) {
        view.nativeForegroundColor = foreground
        view.nativeBackgroundColor = background
        view.selectedTextBackgroundColor = selection
        view.caretColor = caret
        view.installColors(
            ansi.map {
                SwiftTerm.Color(
                    red8: UInt16(($0 >> 16) & 0xFF), green8: UInt16(($0 >> 8) & 0xFF), blue8: UInt16($0 & 0xFF))
            })
    }
}
