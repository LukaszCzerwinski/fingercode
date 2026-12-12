import SwiftUI

/// Spacing on a 4-pt grid and the two corner radii the app uses.
public enum Space {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 40
}

public enum Radius {
    public static let control: CGFloat = 6
    public static let panel: CGFloat = 10
}

extension Font {
    /// The expanded-width wordmark face; used only for the product name.
    public static func wordmark(size: CGFloat) -> Font {
        .system(size: size, weight: .semibold).width(.expanded)
    }

    public static let fcTitle = Font.system(size: 20, weight: .semibold)
    public static let fcHeading = Font.system(size: 13, weight: .semibold)
    public static let fcBody = Font.system(size: 13)
    public static let fcCaption = Font.system(size: 11)
    public static let fcCode = Font.system(size: 12, design: .monospaced)
}
