import CoreText
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The hero's face: SF Pro Rounded Heavy, the family iOS uses for its StandBy clock, sized so its
/// cap height matches the reference's 216 reference pixels. No outlines are traced; the glyphs are
/// the system font's own.
enum HeroFont {
    /// The reference's cap height in reference pixels.
    static let capHeight: CGFloat = 216

    /// SF Pro Rounded at the weight the reference uses.
    static func ctFont(size: CGFloat, black: Bool = false) -> CTFont {
        #if canImport(UIKit)
        let base = UIFont.systemFont(ofSize: size, weight: black ? .black : .heavy)
        let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        return UIFont(descriptor: descriptor, size: size) as CTFont
        #else
        let base = NSFont.systemFont(ofSize: size, weight: black ? .black : .heavy)
        let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        return (NSFont(descriptor: descriptor, size: size) ?? base) as CTFont
        #endif
    }

    /// The font size whose cap height is `capHeight`.
    static func size(forCapHeight capHeight: CGFloat = capHeight) -> CGFloat {
        100 * capHeight / CTFontGetCapHeight(ctFont(size: 100))
    }

    /// One digit's outline and its ink size, in reference pixels. `fontScale` adjusts the point
    /// size, `widthScale` condenses the glyph horizontally about its ink's left edge.
    static func glyph(_ digit: Character, capHeight: CGFloat = capHeight,
                      fontScale: CGFloat = 1, widthScale: CGFloat = 1,
                      black: Bool = false) -> (path: CGPath, size: CGSize)? {
        let font = ctFont(size: size(forCapHeight: capHeight) * fontScale, black: black)
        var characters = Array(String(digit).utf16)
        var glyph = CGGlyph(0)
        guard CTFontGetGlyphsForCharacters(font, &characters, &glyph, 1),
              let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return nil }
        let bounds = path.boundingBoxOfPath
        guard widthScale != 1 else { return (path, bounds.size) }
        var transform = CGAffineTransform(a: widthScale, b: 0, c: 0, d: 1, tx: 0, ty: 0)
        transform.tx = bounds.minX - bounds.minX * widthScale
        guard let condensed = path.copy(using: &transform) else { return (path, bounds.size) }
        return (condensed, condensed.boundingBoxOfPath.size)
    }
}
