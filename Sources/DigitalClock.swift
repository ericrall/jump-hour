import AppKit
import CoreText

/// The menu's digital time: the full date and time in type.
///
/// Rendered as a template image exactly like the dial, so the system tints it for
/// light, dark and highlighted bars.
enum DigitalClock {
    /// "Fri, Nov 27 · 1:41 PM" (localised date order; 24 h follows the app's setting,
    /// not the system's).
    static func text(for date: Date, use24Hour: Bool, locale: Locale = .current) -> String {
        "\(TimeFormat.day(from: date, locale: locale)) · \(TimeFormat.string(from: date, use24Hour: use24Hour, locale: locale))"
    }

    /// Matches the menu bar's own clock type: system regular at 13 pt, centred on cap
    /// height in a 22 pt tile.
    static func font() -> NSFont {
        NSFont.systemFont(ofSize: 13, weight: .regular)
    }

    static func image(text: String, scale: CGFloat, height: CGFloat = IconFactory.side,
                      ink: DialInk = .template) -> NSImage {
        let font = font()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: ink.numeral,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let padding: CGFloat = 6
        let width = ceil(textWidth + padding * 2)
        let pixelsWide = max(1, Int((width * scale).rounded()))
        let pixelsHigh = max(1, Int((height * scale).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else {
            return NSImage(size: NSSize(width: width, height: height))
        }
        rep.size = NSSize(width: width, height: height)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let cg = context.cgContext
        cg.scaleBy(x: scale, y: scale)
        cg.clear(CGRect(x: 0, y: 0, width: width, height: height))
        cg.textPosition = CGPoint(x: (width - textWidth) / 2, y: (height - font.capHeight) / 2)
        CTLineDraw(line, cg)
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }
}
