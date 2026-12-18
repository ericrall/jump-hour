import Foundation

/// Keeping a coloured minute mark readable on a white filled disc.
enum InkContrast {
    /// How much of the colour survives when the disc behind it is white.
    static let factor: CGFloat = 0.52

    /// The colour multiplied towards black. Kept as plain arithmetic so the rule is testable
    /// without AppKit.
    static func darkened(red: CGFloat, green: CGFloat, blue: CGFloat) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        (red * factor, green * factor, blue * factor)
    }

    /// WCAG relative luminance, for the tests and for judging a shade.
    static func luminance(red: CGFloat, green: CGFloat, blue: CGFloat) -> CGFloat {
        0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    private static func linear(_ channel: CGFloat) -> CGFloat {
        channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }

    /// Contrast against white.
    static func contrastOnWhite(red: CGFloat, green: CGFloat, blue: CGFloat) -> CGFloat {
        1.05 / (luminance(red: red, green: green, blue: blue) + 0.05)
    }
}
