import CoreGraphics
import SwiftUI

/// The panel's hero clock: an exact reproduction of the reference picture. The four digits it
/// shows (0–3) are traced from it; the other six come from the closest system face, normalised to
/// the same cap height. The layout — advances, tracking, the colon gap, the baseline — is
/// calibrated so 12:30 lands on the reference's pixels.
struct MenuHeroClock: View {
    /// Everything that was calibrated against the reference picture. The panel uses `default`;
    /// the review harness sweeps these to minimise the measured difference.
    struct Tuning {
        var offsetX: CGFloat = -1.1218
        var offsetY: CGFloat = -0.5803
        var scale: CGFloat = 1.0023
        var tracking: CGFloat = 0
        var colonGap: CGFloat = 0
        var stroke: CGFloat = 1.4581
        /// The face is SF Pro Rounded; these let the calibrated size and width match the picture.
        var fontScale: CGFloat = 0.96
        /// 0 is SF Rounded Heavy, 1 is SF Rounded Black.
        var fontBlack: CGFloat = 0
        /// 0 alternates the two tones by slot (the reference's rule); 1 interpolates them across
        /// the four slots, which is what the "9:41" style themes do.
        var gradientSlots: CGFloat = 0
        var widthScale: CGFloat = 0.9403
        var orbRadius: CGFloat = 27.7227
        var orb2Radius: CGFloat = 0
        /// The pearls' own colour; nil derives it from the theme's second tone lifted towards
        /// white, which is what the stand-by themes do.
        var pearlTone: Color? = nil
        var orbCore: CGFloat = 0.92
        var orbMid: CGFloat = 0.90
        var orbRim: CGFloat = 0.88
        var orbInner: CGFloat = 0.9483
        var joinWidth: CGFloat = 0.9475
        var joinAlpha: CGFloat = 0.3388
        var joinBands: CGFloat = 24
        var joinProfile: CGFloat = 2
        var joinMode: CGFloat = 0
        var joinSoftness: CGFloat = 0
        var rimWidth: CGFloat = 0
        var rimAlpha: CGFloat = 0
        var rimBlur: CGFloat = 4
        var blur: CGFloat = 0
        var glowWidth: CGFloat = 0
        var glowAlpha: CGFloat = 0
        var glowSteps: CGFloat = 1
        var highlightDX: CGFloat = -7
        var highlightDY: CGFloat = -7
        var highlightAlpha: CGFloat = 0.0184
        var highlightRadius: CGFloat = 0.7693
        /// Per-digit ink offsets: where a traced glyph's ink sits relative to the advance the
        /// layout gives it.
        /// Per-slot placement, in degrees/nudges, keyed by the digit's position in the time
        /// (hour tens, hour units, minute tens, minute units) - not by which digit it is. A slot
        /// keeps its tilt whatever number lands in it.
        var positionTilts: [CGFloat] = [-4.614, 0.85, 3.835, 2]
        var positionOffsets: [CGPoint] = [CGPoint(x: 1.854, y: 0.046), CGPoint(x: 2.371, y: -1.286),
                                          CGPoint(x: -2.967, y: 0.193), CGPoint(x: 0.072, y: 0.5)]
        var orbOffset1: CGPoint = CGPoint(x: -3.0926, y: -0.5279)
        var orbOffset2: CGPoint = CGPoint(x: 12.5272, y: 4.9519)
    }

    let hour: String
    let minute: String
    let meridiem: String?
    var tuning = Tuning()
    /// The reference's two tones. A custom colour replaces the first and gets a lighter second.
    var accent: Color = Color(red: 252 / 255, green: 93 / 255, blue: 76 / 255)
    /// How opaque each digit is. 1 is the picture's solid digits; lower values make the digits
    /// themselves show through, which is what a "transparent number" theme does.
    var digitAlpha: CGFloat = 1
    var alternate: Color = Color(red: 255 / 255, green: 134 / 255, blue: 124 / 255)

    private static let design = CGSize(width: 600, height: 272)
    private static let baseline: CGFloat = 242
    private static let orbCentres: [CGPoint] = [CGPoint(x: 269, y: 86), CGPoint(x: 259, y: 181)]

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let scale = min(size.width / Self.design.width, size.height / Self.design.height)
                let origin = CGPoint(x: (size.width - Self.design.width * scale) / 2,
                                     y: (size.height - Self.design.height * scale) / 2)
                context.clip(to: Path(CGRect(origin: .zero, size: size)))
                context.translateBy(x: origin.x, y: origin.y)
                context.scaleBy(x: scale, y: scale)
                draw(in: &context)
            }
        }
    }

    /// The glyphs in drawing order with their left edges, and the colon gap's midpoint.
    private struct Placed {
        var path: CGPath
        var inkSize: CGSize
        var digit: Character
        var x: CGFloat
        var index: Int
        var isGroupStart: Bool
    }

    private func layout() -> (placed: [Placed], orbX: CGFloat, inkWidth: CGFloat) {
        let layout = HeroLayout.make(
            hour: hour, minute: minute,
            tracking: tuning.tracking != 0 ? tuning.tracking : HeroMetrics.tracking,
            colonGap: tuning.colonGap != 0 ? tuning.colonGap : HeroMetrics.colonGap,
            width: { HeroFont.glyph($0, fontScale: tuning.fontScale,
                                    widthScale: tuning.widthScale,
                                    black: tuning.fontBlack > 0.5)?.size.width ?? 0 })
        let placed = layout.items.compactMap { item -> Placed? in
            guard let glyph = HeroFont.glyph(item.digit, fontScale: tuning.fontScale,
                                             widthScale: tuning.widthScale,
                                             black: tuning.fontBlack > 0.5) else { return nil }
            return Placed(path: glyph.path, inkSize: glyph.size, digit: item.digit, x: item.x,
                          index: item.index, isGroupStart: item.isGroupStart)
        }
        return (placed, layout.orbX, layout.inkWidth)
    }

    private func draw(in context: inout GraphicsContext) {
        // The hero is drawn from geometry alone; no picture ships in the app.
        if tuning.blur > 0 {
            context.addFilter(.blur(radius: tuning.blur))
        }
        let (placed, orbX, inkWidth) = layout()
        let left = (Self.design.width - inkWidth) / 2

        // The reference draws each digit over the one to its right, and sets every digit in a
        // soft white halo that is clipped to the ink already on the canvas — the halo lightens
        // the neighbouring digit at the join, never the black field.
        let order = placed
        let centre = CGPoint(x: Self.design.width / 2, y: Self.design.height / 2)
        var inkSoFar = Path()
        var drawnPaths: [Int: Path] = [:]
        var neighbours: [Int: Int] = [:]
        for item in placed where !item.isGroupStart {
            if let partner = placed.first(where: { $0.index == item.index - 1 }) {
                neighbours[item.index] = partner.index
            }
        }
        for item in order {
            let top = Self.baseline - (item.inkSize.height - Self.overshoot(item.digit))
            let colour: Color = tuning.gradientSlots > 0
                ? Self.mixed(accent, alternate,
                             amount: CGFloat(min(max(item.index, 0), 3)) / 3)
                : (item.index % 2 == 0 ? accent : alternate)
            // CoreText paths have y up; the design has y down. Flip the glyph and place its ink
            // top-left where the layout says it goes.
            let bounds = item.path.boundingBoxOfPath
            let shape = Path(item.path)
            var transform = CGAffineTransform(translationX: centre.x, y: centre.y)
            transform = transform.scaledBy(x: tuning.scale, y: tuning.scale)
            transform = transform.translatedBy(x: -centre.x, y: -centre.y)
            let slot = min(max(item.index, 0), 3)
            let digitOffset = slot < tuning.positionOffsets.count
                ? tuning.positionOffsets[slot] : .zero
            let placeX = left + item.x + tuning.offsetX + digitOffset.x - bounds.minX
            let placeY = top + tuning.offsetY + digitOffset.y + bounds.maxY
            transform = transform.concatenating(
                CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: placeX, ty: placeY))
            let tilt = slot < tuning.positionTilts.count ? tuning.positionTilts[slot] : 0
            if tilt != 0 {
                let pivot = CGPoint(x: placeX + item.inkSize.width / 2,
                                    y: top + tuning.offsetY + digitOffset.y + item.inkSize.height / 2)
                let rotation = CGAffineTransform(translationX: pivot.x, y: pivot.y)
                    .rotated(by: tilt * .pi / 180)
                    .translatedBy(x: -pivot.x, y: -pivot.y)
                transform = transform.concatenating(rotation)
            }
            var glyph = context
            glyph.concatenate(transform)
            if tuning.glowWidth > 0, tuning.glowAlpha > 0, !inkSoFar.isEmpty {
                var halo = glyph
                halo.clip(to: inkSoFar, style: FillStyle(eoFill: false))
                let steps = max(1, Int(tuning.glowSteps))
                for step in 0..<steps {
                    let width = tuning.glowWidth * (1 - CGFloat(step) / CGFloat(steps))
                    halo.stroke(shape, with: .color(.white.opacity(tuning.glowAlpha)),
                                lineWidth: width)
                }
            }
            let ink = colour.opacity(digitAlpha)
            glyph.fill(shape, with: .color(ink), style: FillStyle(eoFill: true))
            // The reference's anti-aliased seams between touching digits are not black; a hairline
            // of the same colour closes the gap the colour masks leave.
            glyph.stroke(shape, with: .color(ink), lineWidth: tuning.stroke)
            if tuning.rimWidth > 0, tuning.rimAlpha > 0, !item.isGroupStart {
                let placedShape = shape.applying(transform)
                let bounds = placedShape.boundingRect
                var rim = context
                rim.clip(to: Path(CGRect(x: bounds.minX, y: bounds.minY,
                                         width: bounds.width / 2, height: bounds.height)))
                rim.clip(to: placedShape, style: FillStyle(eoFill: true))
                if tuning.rimBlur > 0 { rim.addFilter(.blur(radius: tuning.rimBlur)) }
                rim.stroke(placedShape, with: .color(.white.opacity(tuning.rimAlpha)),
                           lineWidth: tuning.rimWidth)
            }
            inkSoFar.addPath(shape, transform: transform)
            drawnPaths[item.index] = shape.applying(transform)
        }

        // The digit in front lets the partner's ink show through where the pair meets: the
        // partner's shape, a quarter white, blurred a hair and clipped to the digit in front.
        // The patches already carry that pale band, so it is only drawn for vector digits.
        if tuning.joinWidth > 0, tuning.joinAlpha > 0 {
            for (index, partner) in neighbours {
                guard let target = drawnPaths[index], let outline = drawnPaths[partner] else { continue }
                var join = context
                join.clip(to: target, style: FillStyle(eoFill: true))
                join.addFilter(.blur(radius: tuning.joinWidth))
                join.fill(outline, with: .color(.white.opacity(tuning.joinAlpha)),
                          style: FillStyle(eoFill: false))
            }
        }

        for (index, centre) in Self.orbCentres.enumerated() {
            let orbOffset = index == 0 ? tuning.orbOffset1 : tuning.orbOffset2
            let centreX = left + orbX + (centre.x - 269) + tuning.offsetX + orbOffset.x
            let centrePoint = CGPoint(x: centreX, y: centre.y + tuning.offsetY + orbOffset.y)
            let orb = orb(centre: centrePoint)
            // The reference's orbs are pearls: a soft grey core, a light from the upper left and
            // a feathered edge.
            // A pearl: the reference's own profile — bright in the middle, slightly darker
            // towards the rim, then feathered to nothing at the edge.
            let radius = index == 1 && tuning.orb2Radius > 0 ? tuning.orb2Radius : tuning.orbRadius
            // Sampled from the reference's pearls: a warm white, not pure white, and nearly
            // opaque - the picture's pearls read as solid little beads, not grey ghosts.
            let pearl = tuning.pearlTone ?? Self.mixed(alternate, .white, amount: 0.88)
            let gradient = Gradient(stops: [
                .init(color: pearl.opacity(tuning.orbCore), location: 0),
                .init(color: pearl.opacity(tuning.orbMid), location: 0.6),
                .init(color: pearl.opacity(tuning.orbRim), location: tuning.orbInner),
                .init(color: pearl.opacity(0), location: 1),
            ])
            context.fill(orb,
                         with: .radialGradient(gradient, center: centrePoint,
                                               startRadius: 0, endRadius: radius))
            if tuning.highlightAlpha > 0 {
                var pearl = context
                pearl.clip(to: orb)
                let highlightCentre = CGPoint(x: centrePoint.x + tuning.highlightDX,
                                              y: centrePoint.y + tuning.highlightDY)
                let highlight = Gradient(stops: [
                    .init(color: .white.opacity(tuning.highlightAlpha), location: 0),
                    .init(color: .white.opacity(0), location: 1),
                ])
                pearl.fill(orb, with: .radialGradient(highlight, center: highlightCentre,
                                                      startRadius: 0,
                                                      endRadius: radius * tuning.highlightRadius))
            }
        }

        if let meridiem, !meridiem.isEmpty {
            let small = context.resolve(Text(meridiem)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundColor(accent))
            context.draw(small, at: CGPoint(x: Self.design.width - 16, y: 18), anchor: .trailing)
        }
    }

    /// A straight mix of two SwiftUI colours (the platform's own `mix` is newer than the
    /// deployment target).
    private static func mixed(_ a: Color, _ b: Color, amount: CGFloat) -> Color {
        let t = min(max(amount, 0), 1)
        guard let ca = NSColor(a).usingColorSpace(.sRGB),
              let cb = NSColor(b).usingColorSpace(.sRGB) else { return a }
        return Color(.sRGB,
                     red: ca.redComponent + (cb.redComponent - ca.redComponent) * t,
                     green: ca.greenComponent + (cb.greenComponent - ca.greenComponent) * t,
                     blue: ca.blueComponent + (cb.blueComponent - ca.blueComponent) * t,
                     opacity: 1)
    }

    /// The glyphs are round-bottomed (the bowls overshoot the baseline); the figure's own
    /// overshoot, in reference pixels.
    private static func overshoot(_ digit: Character) -> CGFloat {
        "023689".contains(digit) ? 2 : 0
    }

    private func orb(centre: CGPoint) -> Path {
        Path(ellipseIn: CGRect(x: centre.x - tuning.orbRadius, y: centre.y - tuning.orbRadius,
                               width: tuning.orbRadius * 2, height: tuning.orbRadius * 2))
    }
}
