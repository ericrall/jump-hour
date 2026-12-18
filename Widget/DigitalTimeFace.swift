import CoreText
import SwiftUI

/// Renders the combined `HH:MM` digital hero clock in either:
/// - **Horizontal (`HH:MM` + pearl colon orbs)**: for `.systemMedium`, `.systemSmall` horizontal
///   mode, and the iOS app.
/// - **Stacked (`HH` over `MM`)**: for `.systemSmall` CarPlay 1-stack / Home Screen tiles where
///   giant digits maximize half-second legibility.
///
/// Uses only plain paths, clipping, and radial gradients — zero blend modes and zero `Canvas`
/// filters — so WidgetKit archives cleanly across iOS, CarPlay, StandBy, and macOS.
struct DigitalTimeView: View {
    let date: Date
    var use24Hour: Bool = false
    var layoutMode: DigitalSmallLayout = .horizontal
    var color: DigitalClockColor = .coral
    var appearance: WidgetAppearance = .black
    /// True when WidgetKit removes the container background (Clear / Tinted / CarPlay glass).
    var usesSystemGlass: Bool = false

    private var hourText: String {
        DialMath.hourText(hour: DialMath.hour(from: date), use24Hour: use24Hour)
    }

    private var minuteText: String {
        DialMath.minuteText(minute: DialMath.minute(from: date))
    }

    var body: some View {
        let hour = hourText
        let minute = minuteText
        let palette = color.palette(for: appearance, usesSystemGlass: usesSystemGlass)

        Canvas { context, size in
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            let layout: DigitalTimeLayout = switch layoutMode {
            case .horizontal:
                DigitalTimeLayout.makeHorizontal(hour: hour, minute: minute) { Self.glyph(for: $0)?.size.width ?? 0 }
            case .stacked:
                DigitalTimeLayout.makeStacked(hour: hour, minute: minute) { Self.glyph(for: $0)?.size.width ?? 0 }
            }

            // Slight outer breathing margin (5% horizontal / 4% vertical) so rounded corners never clip.
            let padX = size.width * 0.045
            let padY = size.height * 0.045
            let availW = max(1, size.width - padX * 2)
            let availH = max(1, size.height - padY * 2)
            let scale = min(availW / layout.designSize.width, availH / layout.designSize.height)
            let origin = CGPoint(
                x: (size.width - layout.designSize.width * scale) / 2,
                y: (size.height - layout.designSize.height * scale) / 2
            )

            context.translateBy(x: origin.x, y: origin.y)
            context.scaleBy(x: scale, y: scale)
            draw(layout: layout, palette: palette, in: &context)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(hour):\(minute)")
    }

    /// Precomputed digit glyph outlines for `0`–`9` at the unified hero scale.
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

    private static func glyph(for digit: Character) -> (path: CGPath, size: CGSize)? {
        if let existing = cachedGlyphs[digit] { return existing }
        return HeroFont.glyph(
            digit,
            fontScale: DigitalWidgetLayout.fontScale,
            widthScale: DigitalWidgetLayout.widthScale
        )
    }

    private func draw(layout: DigitalTimeLayout, palette: DigitalClockColor.Palette,
                      in context: inout GraphicsContext) {
        var drawnPaths: [Int: Path] = [:]

        for (index, placed) in layout.digits.enumerated() {
            guard let g = Self.glyph(for: placed.digit) else { continue }
            let transform = Self.glyphTransform(for: placed, path: g.path, inkSize: g.size)
            let shape = Path(g.path)
            let ink = placed.isAlternate ? palette.alternate : palette.primary

            var glyphContext = context
            glyphContext.concatenate(transform)
            glyphContext.fill(shape, with: .color(ink), style: FillStyle(eoFill: true))
            if palette.drawsStroke {
                glyphContext.stroke(shape, with: .color(ink),
                                    lineWidth: DigitalWidgetLayout.strokeWidth)
            }
            drawnPaths[index] = shape.applying(transform)
        }

        // Pure clip + fill overlap join between adjacent digits in the same group.
        for (index, placed) in layout.digits.enumerated() {
            guard let partnerIndex = placed.joinPartnerIndex,
                  let front = drawnPaths[index],
                  let back = drawnPaths[partnerIndex] else { continue }
            var join = context
            join.clip(to: front, style: FillStyle(eoFill: true))
            join.fill(back, with: .color(palette.join), style: FillStyle(eoFill: false))
        }

        drawOrbs(at: layout.orbCentres, radius: layout.orbRadius, palette: palette, in: &context)
    }

    static func glyphTransform(for placed: DigitalTimeLayout.PlacedDigit,
                               path: CGPath,
                               inkSize: CGSize) -> CGAffineTransform {
        let bounds = path.boundingBoxOfPath
        let top = placed.baseline - (inkSize.height - DigitalWidgetLayout.overshoot(placed.digit))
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

    private func drawOrbs(at centres: [CGPoint], radius: CGFloat,
                          palette: DigitalClockColor.Palette,
                          in context: inout GraphicsContext) {
        guard !centres.isEmpty else { return }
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
