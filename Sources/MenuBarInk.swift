import AppKit

extension NSColor {
    /// The icon's own ink, kept readable on whichever bar it lands on. The menu bar is transparent
    /// in macOS 26 and reports its appearance through the status bar button, so a colour that reads
    /// on a dark bar can vanish on a light one: pale inks are darkened for a light bar, dark inks
    /// are lifted for a dark one, and the hue is left alone.
    func menuBarInk(for appearance: NSAppearance?) -> NSColor {
        guard let rgb = usingColorSpace(.sRGB) else { return self }
        var red = rgb.redComponent, green = rgb.greenComponent, blue = rgb.blueComponent
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        let isDark = appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if isDark {
            let floor: CGFloat = 0.42
            guard luminance < floor else { return self }
            let t = (floor - luminance) / max(floor, 1 - luminance)
            red += (1 - red) * t
            green += (1 - green) * t
            blue += (1 - blue) * t
        } else {
            let ceiling: CGFloat = 0.62
            guard luminance > ceiling else { return self }
            let t = (luminance - ceiling) / max(ceiling, 0.001)
            red *= (1 - t)
            green *= (1 - t)
            blue *= (1 - t)
        }
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}
