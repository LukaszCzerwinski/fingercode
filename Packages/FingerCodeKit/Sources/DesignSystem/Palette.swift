import AppKit
import SwiftUI

extension Color {
    /// A color that resolves differently in light and dark appearance.
    init(light: UInt32, dark: UInt32) {
        self.init(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return NSColor(hex: isDark ? dark : light)
            })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1)
    }
}

/// FingerCode's palette: warm-neutral surfaces, one amber accent for selection and primary actions.
/// The status hues are reserved for session state and never used as decoration.
public enum Palette {
    // Surfaces, from the window back (canvas) up to raised controls.
    public static let canvas = Color(light: 0xFBFAF8, dark: 0x191718)
    public static let surface = Color(light: 0xF3F1ED, dark: 0x211F20)
    public static let raised = Color(light: 0xE9E6E0, dark: 0x2C292A)
    public static let line = Color(light: 0xDAD6CE, dark: 0x3A3637)

    // Text.
    public static let ink = Color(light: 0x1E1B19, dark: 0xECE7E1)
    public static let inkSecondary = Color(light: 0x5F5852, dark: 0xA8A09A)
    public static let inkTertiary = Color(light: 0x8C847D, dark: 0x756E69)

    // Accent. Darkened in light mode to keep AA contrast on the light surfaces.
    public static let accent = Color(light: 0x8A5F0C, dark: 0xD8A343)
    public static let onAccent = Color(light: 0xFFFFFF, dark: 0x1B1509)

    // Session status.
    public static let working = Color(light: 0x0F7F74, dark: 0x4FC1B0)
    public static let needsInput = Color(light: 0xC2410C, dark: 0xFF8A5C)
    public static let unread = Color(light: 0x2F5FD0, dark: 0x7AA2FF)
    public static let error = Color(light: 0xC0262D, dark: 0xF2666C)
    public static let success = Color(light: 0x2E7D32, dark: 0x7CC47F)
    /// A problem that does not stop the code from building.
    public static let warning = Color(light: 0xB98518, dark: 0xD9A441)

    /// Project tags: eight hues told apart at a glance, each readable on both appearances.
    public static func tag(_ name: String) -> Color {
        switch name {
        case "amber": Color(light: 0xA86A00, dark: 0xE0A93B)
        case "coral": Color(light: 0xC2502A, dark: 0xF08A63)
        case "rose": Color(light: 0xB8336A, dark: 0xF07CA6)
        case "violet": Color(light: 0x6D4BC4, dark: 0xA58BF5)
        case "blue": Color(light: 0x2F5FD0, dark: 0x7AA2FF)
        case "teal": Color(light: 0x0F7F74, dark: 0x4FC1B0)
        case "green": Color(light: 0x3A7D2C, dark: 0x86C56F)
        default: Color(light: 0x5F6B7A, dark: 0x9AA7B8)
        }
    }
}
