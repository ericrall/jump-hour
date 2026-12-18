import CoreText
import SwiftUI

/// Colour themes for the split digital clock widgets: the menu bar hero's coral by default, the
/// menu panel's palette swatches, and an adaptive monochrome ink.
enum DigitalClockColor: String, CaseIterable, Sendable {
    case coral
    case red
    case orange
    case yellow
    case green
    case mint
    case teal
    case blue
    case indigo
    case purple
    case pink
    case monochrome

    struct RGB: Sendable {
        let r: Double
        let g: Double
        let b: Double

        static let white = RGB(r: 1, g: 1, b: 1)

        var color: Color {
            Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
        }

        func mixed(with other: RGB, amount: Double) -> RGB {
            let t = min(max(amount, 0), 1)
            return RGB(
                r: r + (other.r - r) * t,
                g: g + (other.g - g) * t,
                b: b + (other.b - b) * t
            )
        }
    }

    struct Palette: Sendable {
        let primary: Color
        let alternate: Color
        let join: Color
        let pearl: Color
        let drawsStroke: Bool
    }

    /// Base sRGB accent for each theme (matching `PanelPalette`'s swatches and hero coral).
    private func accentRGB(for appearance: WidgetAppearance) -> RGB {
        switch self {
        case .coral: return RGB(r: 252 / 255, g: 93 / 255, b: 76 / 255)
        case .red: return RGB(r: 1.000, g: 0.231, b: 0.188)
        case .orange: return RGB(r: 1.000, g: 0.584, b: 0.000)
        case .yellow:
            return appearance == .white
                ? RGB(r: 0.945, g: 0.675, b: 0.000)
                : RGB(r: 1.000, g: 0.800, b: 0.000)
        case .green: return RGB(r: 0.204, g: 0.780, b: 0.349)
        case .mint: return RGB(r: 0.000, g: 0.780, b: 0.745)
        case .teal: return RGB(r: 0.188, g: 0.690, b: 0.780)
        case .blue: return RGB(r: 0.000, g: 0.478, b: 1.000)
        case .indigo: return RGB(r: 0.345, g: 0.337, b: 0.839)
        case .purple: return RGB(r: 0.686, g: 0.322, b: 0.871)
        case .pink: return RGB(r: 1.000, g: 0.176, b: 0.333)
        case .monochrome:
            return appearance == .white
                ? RGB(r: 0.06, g: 0.06, b: 0.08)
                : RGB(r: 1.00, g: 1.00, b: 1.00)
        }
    }

    private func alternateRGB(for appearance: WidgetAppearance) -> RGB {
        switch self {
        case .coral:
            return RGB(r: 255 / 255, g: 134 / 255, b: 124 / 255)
        case .monochrome:
            return appearance == .white
                ? RGB(r: 0.34, g: 0.34, b: 0.38)
                : RGB(r: 0.76, g: 0.76, b: 0.79)
        default:
            let amount = appearance == .white ? 0.24 : 0.27
            return accentRGB(for: appearance).mixed(with: .white, amount: amount)
        }
    }

    func palette(for appearance: WidgetAppearance, usesSystemGlass: Bool) -> Palette {
        if usesSystemGlass {
            return Palette(
                primary: .primary,
                alternate: .primary.opacity(0.72),
                join: .primary.opacity(0.28),
                pearl: .primary,
                drawsStroke: false
            )
        }

        let primary = accentRGB(for: appearance)
        let alternate = alternateRGB(for: appearance)

        switch appearance {
        case .black:
            let pearl = self == .monochrome
                ? RGB(r: 0.95, g: 0.95, b: 0.97)
                : alternate.mixed(with: .white, amount: 0.88)
            let joinAlpha = self == .monochrome ? 0.45 : 0.34
            return Palette(
                primary: primary.color,
                alternate: alternate.color,
                join: Color.white.opacity(joinAlpha),
                pearl: pearl.color,
                drawsStroke: true
            )
        case .white:
            let pearl: RGB
            if self == .monochrome {
                pearl = RGB(r: 0.56, g: 0.56, b: 0.60)
            } else {
                // On a white plate, near-white pearls vanish; a frosted tinted stone keeps the
                // split dots crisp against both the background and the coloured digits.
                pearl = primary.mixed(with: RGB(r: 0.56, g: 0.56, b: 0.60), amount: 0.72)
            }
            let joinAlpha = self == .monochrome ? 0.32 : 0.36
            return Palette(
                primary: primary.color,
                alternate: alternate.color,
                join: Color.white.opacity(joinAlpha),
                pearl: pearl.color,
                drawsStroke: true
            )
        }
    }
}

/// Renders either the Hour or Minute half of the menu bar's digital hero clock inside a square
/// widget tile, with the matching half of the two colon pearls flush against the shared seam edge.
///
/// Uses only plain paths, clipping, and radial gradients — no blend modes and no `Canvas` filters —
/// so WidgetKit archives it cleanly on both macOS and iOS.
struct DigitalWidgetView: View {
    let date: Date
    let side: DigitalWidgetSide
    var use24Hour: Bool = false
    var dots: DigitalDotsMode = .half
    var color: DigitalClockColor = .coral
    var appearance: WidgetAppearance = .black
    /// True when WidgetKit has removed the container background (Clear / Tinted widget style).
    var usesSystemGlass: Bool = false

    private var displayText: String {
        switch side {
        case .hour:
            return DialMath.hourText(hour: DialMath.hour(from: date), use24Hour: use24Hour)
        case .minute:
            return DialMath.minuteText(minute: DialMath.minute(from: date))
        }
    }

    private var accessibilityDescription: String {
        switch side {
        case .hour: return "Hour \(displayText)"
        case .minute: return "Minute \(displayText)"
        }
    }

    var body: some View {
        let text = displayText
        let palette = color.palette(for: appearance, usesSystemGlass: usesSystemGlass)
        Canvas { context, size in
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            let design = DigitalWidgetLayout.designSide
            let scale = min(size.width, size.height) / design
            let origin = CGPoint(
                x: (size.width - design * scale) / 2,
                y: (size.height - design * scale) / 2
            )
            context.translateBy(x: origin.x, y: origin.y)
            context.scaleBy(x: scale, y: scale)
            draw(text: text, palette: palette, in: &context)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
    }

    private struct GlyphData {
        let placed: DigitalWidgetLayout.PlacedDigit
        let path: CGPath
        let inkSize: CGSize
    }

    /// Precomputed digit glyph outlines for `0`–`9` at the unified widget scale, avoiding repeated
    /// CoreText font/path construction across 61-entry minute timeline archives on iOS.
    private static let cachedGlyphs: [Character: (path: CGPath, size: CGSize)] = {
        var result: [Character: (path: CGPath, size: CGSize)] = [:]
        for digit in "0123456789" {
            if let built = HeroFont.glyph(
                digit,
                fontScale: DigitalWidgetLayout.fontScale,
                widthScale: DigitalWidgetLayout.widthScale
            ) {
                result[digit] = built
            }
        }
        return result
    }()

    private func draw(text: String, palette: DigitalClockColor.Palette,
                      in context: inout GraphicsContext) {
        func glyph(for digit: Character) -> (path: CGPath, size: CGSize)? {
            if let existing = Self.cachedGlyphs[digit] { return existing }
            return HeroFont.glyph(
                digit,
                fontScale: DigitalWidgetLayout.fontScale,
                widthScale: DigitalWidgetLayout.widthScale
            )
        }

        let layout = DigitalWidgetLayout.make(side: side, text: text, dots: dots) { digit in
            glyph(for: digit)?.size.width ?? 0
        }

        let items: [GlyphData] = layout.digits.compactMap { placed in
            guard let g = glyph(for: placed.digit) else { return nil }
            return GlyphData(placed: placed, path: g.path, inkSize: g.size)
        }

        var drawnPaths: [Path] = []
        for item in items {
            let transform = Self.glyphTransform(for: item)
            let shape = Path(item.path)
            let ink = item.placed.isAlternate ? palette.alternate : palette.primary

            var glyphContext = context
            glyphContext.concatenate(transform)
            glyphContext.fill(shape, with: .color(ink), style: FillStyle(eoFill: true))
            if palette.drawsStroke {
                glyphContext.stroke(shape, with: .color(ink),
                                    lineWidth: DigitalWidgetLayout.strokeWidth)
            }
            drawnPaths.append(shape.applying(transform))
        }

        // Translucent overlap join between the two digits: clip to the front digit and fill the
        // back digit with the lightened tint. Pure clip + fill (no blur filter or blend mode) so
        // WidgetKit archives it cleanly.
        if drawnPaths.count >= 2 {
            let back = drawnPaths[0]
            let front = drawnPaths[1]
            var join = context
            join.clip(to: front, style: FillStyle(eoFill: true))
            join.fill(back, with: .color(palette.join), style: FillStyle(eoFill: false))
        }

        drawOrbs(at: layout.orbCentres, palette: palette, in: &context)
    }

    /// Maps a CoreText glyph (y-up) into virtual design coordinates (y-down) with slot nudge and tilt.
    static func glyphTransform(for digit: Character, path: CGPath, inkSize: CGSize,
                               placed: DigitalWidgetLayout.PlacedDigit) -> CGAffineTransform {
        let bounds = path.boundingBoxOfPath
        let top = DigitalWidgetLayout.baseline - (inkSize.height - DigitalWidgetLayout.overshoot(digit))
        let placeX = placed.x + placed.offset.x - bounds.minX
        let placeY = top + placed.offset.y + bounds.maxY
        var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: placeX, ty: placeY)
        if placed.tilt != 0 {
            let pivot = CGPoint(
                x: placed.x + placed.offset.x + inkSize.width / 2,
                y: top + placed.offset.y + inkSize.height / 2
            )
            let rotation = CGAffineTransform(translationX: pivot.x, y: pivot.y)
                .rotated(by: placed.tilt * .pi / 180)
                .translatedBy(x: -pivot.x, y: -pivot.y)
            transform = transform.concatenating(rotation)
        }
        return transform
    }

    private static func glyphTransform(for item: GlyphData) -> CGAffineTransform {
        glyphTransform(for: item.placed.digit, path: item.path,
                       inkSize: item.inkSize, placed: item.placed)
    }

    private func drawOrbs(at centres: [CGPoint], palette: DigitalClockColor.Palette,
                          in context: inout GraphicsContext) {
        let radius = DigitalWidgetLayout.orbRadius
        let gradient = Gradient(stops: [
            .init(color: palette.pearl.opacity(0.92), location: 0),
            .init(color: palette.pearl.opacity(0.90), location: 0.6),
            .init(color: palette.pearl.opacity(0.88), location: 0.9483),
            .init(color: palette.pearl.opacity(0), location: 1),
        ])

        for centre in centres {
            let orb = Path(ellipseIn: CGRect(
                x: centre.x - radius,
                y: centre.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
            context.fill(orb, with: .radialGradient(gradient, center: centre,
                                                    startRadius: 0, endRadius: radius))

            if !usesSystemGlass, DigitalWidgetLayout.highlightAlpha > 0 {
                var specular = context
                specular.clip(to: orb)
                let highlightCentre = CGPoint(
                    x: centre.x + DigitalWidgetLayout.highlightDX,
                    y: centre.y + DigitalWidgetLayout.highlightDY
                )
                let highlight = Gradient(stops: [
                    .init(color: .white.opacity(DigitalWidgetLayout.highlightAlpha), location: 0),
                    .init(color: .white.opacity(0), location: 1),
                ])
                specular.fill(orb, with: .radialGradient(
                    highlight,
                    center: highlightCentre,
                    startRadius: 0,
                    endRadius: radius * DigitalWidgetLayout.highlightRadiusScale
                ))
            }
        }
    }
}
