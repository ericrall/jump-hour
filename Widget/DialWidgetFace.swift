import SwiftUI
import CoreText
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The widget's background: a black square with white ink, or a white one with black ink.
enum WidgetAppearance: String, CaseIterable, Sendable {
    case black
    case white

    var background: Color { self == .black ? .black : .white }
    var ink: Color { self == .black ? .white : .black }
}

/// How the minute hand is drawn.
enum HandStyle: String, CaseIterable, Sendable {
    /// Wide at the digits, narrowing to a point at the frame.
    case tapered
    /// A gentler taper: still wider at the digits, but a broad, rounded tip rather than a point.
    case softTaper
    /// A uniform bar with round ends.
    case bar
    /// A dot riding the outside edge.
    case dot
    /// A short dash riding the outside edge.
    case dash
    /// The minute in words centered directly at the minute position, with no separate hand or bead.
    case words

    /// Hand styles supported on the circular Lock Screen accessory widget (which has no curved text ring).
    static let accessoryCases: [HandStyle] = [.tapered, .softTaper, .bar, .dot, .dash]

    /// Width at the digits and at the frame, as fractions of the tile.
    var widths: (base: CGFloat, tip: CGFloat) {
        switch self {
        case .tapered: return (0.095, 0.022)
        case .softTaper: return (0.085, 0.042)
        case .bar: return (0.075, 0.075)
        case .dot: return (0.050, 0.050)
        case .dash: return (0.050, 0.050)
        case .words: return (0.050, 0.050)
        }
    }

    /// The same shapes in the composition's vocabulary.
    var dialHand: DialHand {
        switch self {
        case .tapered: return .taper
        case .softTaper: return .softTaper
        case .bar: return .stem
        case .dot: return .dot
        case .dash: return .dash
        case .words: return .words
        }
    }
}

/// The hour's typeface: the system's default or the rounded variant.
enum NumeralDesign: String, CaseIterable, Sendable {
    case standard
    case rounded

    var design: Font.Design { self == .rounded ? .rounded : .default }
}

/// The face's frame: the desktop widget is a rounded square, the lock-screen accessory is a circle
/// the system masks, so the hand must reach a circle there and the trim must be a ring.
enum FaceShape {
    case square
    case circle
}

/// The widget's face: no circle. The hour sits large in the middle and the minute hand points
/// at the square's edge — the outer half only, so it never runs into the digits, which carry a
/// knocked-out outline like the menu-bar icon's (the hand disappears behind them).
struct HourRingWidgetView: View {
    let date: Date
    let use24Hour: Bool
    let appearance: WidgetAppearance
    var handStyle: HandStyle = .tapered
    /// The hour numeral's typeface; the ring text follows it.
    var numeralDesign: NumeralDesign = .standard
    /// The accessory (lock-screen) family draws inside a circle; the desktop widget inside a
    /// rounded square.
    var shape: FaceShape = .square
    /// Overrides the ink when the system has taken the container background away (the clear or
    /// tinted widget style): the plate is the system's glass, so the drawing must not assume it is
    /// sitting on the app's black or white colour.
    var inkOverride: Color? = nil
    /// The ring's text - the minute in words - for the small square widget only. The lock-screen
    /// accessory never passes one.
    var ringText: String? = nil

    /// How far a ray from the centre travels before it leaves a rounded rect, so the hand's tip
    /// can stop just inside the frame's trim instead of being sliced by it.
    static func distanceToRoundedRect(dirX: CGFloat, dirY: CGFloat,
                                      halfWidth: CGFloat, halfHeight: CGFloat,
                                      radius: CGFloat) -> CGFloat {
        let tx = halfWidth / max(abs(dirX), 0.0001)
        let ty = halfHeight / max(abs(dirY), 0.0001)
        let edge = min(tx, ty)
        guard radius > 0 else { return edge }
        let cx = (halfWidth - radius) * (dirX >= 0 ? 1 : -1)
        let cy = (halfHeight - radius) * (dirY >= 0 ? 1 : -1)
        let a = dirX * dirX + dirY * dirY
        let b = -2 * (dirX * cx + dirY * cy)
        let c = cx * cx + cy * cy - radius * radius
        let disc = b * b - 4 * a * c
        guard disc >= 0 else { return edge }
        let t = (-b + disc.squareRoot()) / (2 * a)
        return min(edge, t)
    }

    var body: some View {
        Canvas { context, size in
            // The Canvas does not clip its own drawing: without this the hand's round cap pokes
            // past the content area and, on iOS where the content is inset, shows up as a dot.
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            let ink = inkOverride ?? appearance.ink
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let side = min(size.width, size.height)
            let hourText = DialMath.hourText(hour: DialMath.hour(from: date), use24Hour: use24Hour)
            let fraction = CGFloat(DialMath.minuteFraction(minute: DialMath.minute(from: date)))
            let isCircle = shape == .circle
            // The circular Lock Screen family has no curved word ring; fall back to a dot if `.words`
            // is ever selected on a circle so the minute stays readable.
            let effectiveHandStyle: HandStyle = (isCircle && handStyle == .words) ? .dot : handStyle

            // The widget's plate: the trim's margin follows the hand's width, so a thick hand gets
            // a little more room. The composition reads the same numbers as tokens.
            let handWidth = side * effectiveHandStyle.widths.base
            let margin = max(side * 0.030, handWidth * 0.45)
            var tokens: DialMetrics = isCircle ? .accessory : .widget
            tokens.tileInsetFraction = margin / side

            let face = DialFace(side: side, hourText: hourText, minuteFraction: fraction,
                                frame: isCircle ? .circle : .none, inkMode: .ink,
                                hand: effectiveHandStyle.dialHand, showsRing: false, tokens: tokens,
                                beadRadiusFraction: 0.075,
                                measure: { text, size, _ in
                                    Self.numeralMetrics(text, size: size, design: numeralDesign)
                                })
            let plan = DialComposer.plan(face)

            // The hour. Its box is measured by the plan: the hand starts outside it and the box is
            // what knocks the hand out — a glyph-shaped cut would let the hand show through the
            // gap between two digits.
            let numeralSize = plan.numeralSize
            let blockMargin = side * tokens.blockMarginFraction
            let block = CGRect(x: center.x - plan.numeralWidth / 2 - blockMargin,
                               y: center.y - plan.numeralCapHeight / 2 - blockMargin,
                               width: plan.numeralWidth + blockMargin * 2,
                               height: plan.numeralCapHeight + blockMargin * 2)
            let resolved = context.resolve(Text(hourText)
                .font(.system(size: numeralSize, weight: .bold, design: numeralDesign.design))
                .foregroundStyle(ink))

            // The minute: a stem from the plan, or a bead/dash on its orbit. It is clipped to the
            // canvas minus the numeral's block rather than erased with a blend mode - a widget
            // archive cannot carry a destinationOut fill, and a view collection built with one
            // comes back empty.
            let theta = fraction * 2 * .pi
            let dx = sin(theta)
            let dy = -cos(theta)
            var handContext = context
            var handArea = Path(CGRect(origin: .zero, size: size))
            handArea.addPath(Path(roundedRect: block, cornerRadius: blockMargin))
            handContext.clip(to: handArea, style: FillStyle(eoFill: true))
            if let hand = plan.hand {
                Self.drawHand(hand, plan: plan, in: handContext, center: center, dx: dx, dy: dy, ink: ink)
            } else if let bead = plan.bead {
                Self.drawBead(bead, in: handContext, center: center, dx: dx, dy: dy, ink: ink)
            }

            context.draw(resolved, at: center)

            // The ring text: on the square widget only. When `handStyle == .words`, the words ARE
            // the minute hand — always enabled and centered directly at `theta` (the minute angle).
            // Otherwise, optional words sit opposite the hand at `theta + .pi`.
            let effectiveRingText: String? = {
                guard !isCircle else { return nil }
                if let ringText, !ringText.isEmpty { return ringText }
                if effectiveHandStyle == .words {
                    return TimeWords.minuteWords(DialMath.minute(from: date))
                }
                return nil
            }()
            if let effectiveRingText, !effectiveRingText.isEmpty {
                let arcCenterAngle = effectiveHandStyle == .words ? theta : theta + .pi
                Self.drawArcText(effectiveRingText, in: context, center: center, side: side,
                                 radius: plan.reach.ringSlot,
                                 centerAngle: arcCenterAngle,
                                 maxSpan: .pi * 5 / 3,
                                 numeralDesign: numeralDesign,
                                 ink: ink)
            }
        }
    }

    /// Measures the hour numeral with the same face and design the Canvas draws: SwiftUI's own
    /// measurement is not available inside the Canvas closure, and its ink bounds would trim the
    /// side bearings anyway.
    static func numeralMetrics(_ text: String, size: CGFloat,
                               design: NumeralDesign) -> (width: CGFloat, capHeight: CGFloat) {
        let font: CTFont
        #if canImport(UIKit)
        let base = UIFont.systemFont(ofSize: size, weight: .bold)
        if design == .rounded, let descriptor = base.fontDescriptor.withDesign(.rounded) {
            font = UIFont(descriptor: descriptor, size: size) as CTFont
        } else {
            font = base as CTFont
        }
        #else
        let base = NSFont.systemFont(ofSize: size, weight: .bold)
        if design == .rounded, let descriptor = base.fontDescriptor.withDesign(.rounded) {
            font = NSFont(descriptor: descriptor, size: size) ?? base
        } else {
            font = base
        }
        #endif
        let attributes = [kCTFontAttributeName: font] as CFDictionary
        guard let attributed = CFAttributedStringCreate(nil, text as CFString, attributes) else {
            return (size * 0.6, size * 0.7)
        }
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return (width, CTFontGetCapHeight(font))
    }

    /// A stem or taper straight from the plan's band.
    static func drawHand(_ hand: HandPlan, plan: DialPlan, in context: GraphicsContext,
                         center: CGPoint, dx: CGFloat, dy: CGFloat, ink: Color) {
        if hand.fit == .degenerate {
            let theta = atan2(dx, -dy)
            let outer = plan.reach.outer(theta) - plan.reach.gap
            let inner = max(0, outer - plan.side * 0.14)
            var tick = Path()
            tick.move(to: CGPoint(x: center.x + dx * inner, y: center.y + dy * inner))
            tick.addLine(to: CGPoint(x: center.x + dx * outer, y: center.y + dy * outer))
            context.stroke(tick, with: .color(ink),
                           style: StrokeStyle(lineWidth: hand.width, lineCap: .round))
            return
        }
        drawHandSegment(style: hand.style, base: hand.base, tip: hand.tip,
                        width: hand.width, tipWidth: hand.tipWidth,
                        in: context, center: center, dx: dx, dy: dy, ink: ink)
    }

    /// Draws a hand segment along `(dx, dy)` from `base` to `tip`.
    static func drawHandSegment(style: DialHand, base baseDist: CGFloat, tip tipDist: CGFloat,
                                width: CGFloat, tipWidth: CGFloat,
                                in context: GraphicsContext, center: CGPoint,
                                dx: CGFloat, dy: CGFloat, ink: Color) {
        let base = CGPoint(x: center.x + dx * baseDist, y: center.y + dy * baseDist)
        let tip = CGPoint(x: center.x + dx * tipDist, y: center.y + dy * tipDist)
        let px = -dy
        let py = dx
        switch style {
        case .taper, .softTaper:
            // A trapezoid plus a circle at each end, both tangent to its sides.
            let baseHalf = width / 2
            let tipHalf = max(0.01, tipWidth / 2)
            var shape = Path()
            shape.move(to: CGPoint(x: base.x + px * baseHalf, y: base.y + py * baseHalf))
            shape.addLine(to: CGPoint(x: tip.x + px * tipHalf, y: tip.y + py * tipHalf))
            shape.addLine(to: CGPoint(x: tip.x - px * tipHalf, y: tip.y - py * tipHalf))
            shape.addLine(to: CGPoint(x: base.x - px * baseHalf, y: base.y - py * baseHalf))
            shape.closeSubpath()
            context.fill(shape, with: .color(ink))
            context.fill(Path(ellipseIn: CGRect(x: base.x - baseHalf, y: base.y - baseHalf,
                                                width: baseHalf * 2, height: baseHalf * 2)),
                         with: .color(ink))
            context.fill(Path(ellipseIn: CGRect(x: tip.x - tipHalf, y: tip.y - tipHalf,
                                                width: tipHalf * 2, height: tipHalf * 2)),
                         with: .color(ink))
        case .stem, .bar:
            var stem = Path()
            stem.move(to: base)
            stem.addLine(to: tip)
            context.stroke(stem, with: .color(ink),
                           style: StrokeStyle(lineWidth: width, lineCap: .round))
        case .dot, .dash, .words:
            break
        }
    }

    /// A bead on the plan's orbit, or a dash lying along the hand's direction.
    static func drawBead(_ bead: BeadPlan, in context: GraphicsContext, center: CGPoint,
                         dx: CGFloat, dy: CGFloat, ink: Color) {
        let spot = CGPoint(x: center.x + dx * bead.orbit, y: center.y + dy * bead.orbit)
        switch bead.style {
        case .dot:
            context.fill(Path(ellipseIn: CGRect(x: spot.x - bead.radius, y: spot.y - bead.radius,
                                                width: bead.radius * 2, height: bead.radius * 2)),
                         with: .color(ink))
        case .dash:
            var tick = Path()
            tick.addRoundedRect(in: CGRect(x: -bead.dashLength / 2, y: -bead.radius,
                                           width: bead.dashLength, height: bead.radius * 2),
                                cornerSize: CGSize(width: bead.radius, height: bead.radius))
            var layer = context
            layer.translateBy(x: spot.x, y: spot.y)
            layer.rotate(by: .radians(Double(atan2(dy, dx))))
            layer.fill(tick, with: .color(ink))
        default:
            break
        }
    }

    /// Lays text along a circular arc centred at `centerAngle` (0 = 12 o'clock, `.pi` = 6 o'clock),
    /// flipping glyphs in the lower half so they always read left-to-right. Shared by the
    /// minutes-in-words dial widget and the calendar date widget.
    static func drawArcText(_ rawText: String, in context: GraphicsContext, center: CGPoint,
                            side: CGFloat, radius: CGFloat, centerAngle: CGFloat,
                            maxSpan: CGFloat = .pi * 5 / 3,
                            numeralDesign: NumeralDesign, ink: Color) {
        let text = rawText.hasSuffix(".") ? String(rawText.dropLast()) : rawText
        let characters = Array(text)
        guard !characters.isEmpty else { return }

        // In the lower half the string is laid out backwards so the whole word turns around and
        // still reads left to right. Laying it out backwards (rather than reversing the angles of a
        // forward layout) keeps every gap equal to that letter's own advance.
        let flipped = cos(centerAngle) < 0
        var chosen: (size: CGFloat, placed: ArcTextLayout.Placed)?
        for size in [0.064, 0.077, 0.090, 0.101, 0.107].map({ side * $0 }) {
            let advances = Self.ringAdvances(for: characters, size: size)
            let ellipsis = Self.advances(of: "…", size: size).reduce(0, +)
            let widths = flipped ? Array(advances.reversed()) : advances
            let placed = ArcTextLayout.place(widths: widths, radius: radius,
                                             centerAngle: centerAngle,
                                             maxSpan: maxSpan, ellipsisWidth: ellipsis)
            if placed.truncated, chosen != nil { break }
            chosen = (size, placed)
            if placed.truncated { break }
        }
        guard let chosen else { return }

        for index in chosen.placed.angles.indices {
            let mid = flipped
                ? chosen.placed.angles[chosen.placed.angles.count - 1 - index]
                : chosen.placed.angles[index]
            let glyph = index < chosen.placed.characters ? String(characters[index]) : "\u{2026}"
            let resolved = context.resolve(Text(glyph)
                .font(.system(size: chosen.size, weight: .medium, design: numeralDesign.design))
                .foregroundStyle(ink))
            var layer = context
            layer.translateBy(x: center.x, y: center.y)
            layer.rotate(by: .radians(Double(mid + (flipped ? .pi : 0))))
            layer.draw(resolved, at: CGPoint(x: 0, y: flipped ? radius : -radius))
        }
    }

    /// Advances tuned for a ring of text: normal tracking, real word spaces (a little wider than
    /// the font's), and a wider space after a comma.
    static func ringAdvances(for characters: [Character], size: CGFloat) -> [CGFloat] {
        let text = String(characters)
        var advances = advances(of: text, size: size)
        guard advances.count == characters.count else { return advances }
        let tracking: CGFloat = 1.04
        for index in characters.indices {
            var advance = advances[index] * tracking
            if characters[index] == " " {
                advance *= 1.28
                if index > 0, characters[index - 1] == "," { advance *= 1.5 }
            }
            advances[index] = advance
        }
        return advances
    }

    /// The typographic advance of every glyph, straight from CoreText. SwiftUI's own measurement
    /// returns the drawn (ink) bounds, which has no side bearings and trims trailing spaces, so
    /// placing glyphs by it made the arc look cramped.
    static func advances(of text: String, size: CGFloat) -> [CGFloat] {
        let font: CTFont
        #if canImport(UIKit)
        font = UIFont.systemFont(ofSize: size, weight: .semibold) as CTFont
        #else
        font = NSFont.systemFont(ofSize: size, weight: .semibold) as CTFont
        #endif
        let attributes = [kCTFontAttributeName: font] as CFDictionary
        guard let attributed = CFAttributedStringCreate(nil, text as CFString, attributes) else {
            return text.map { _ in size * 0.5 }
        }
        let line = CTLineCreateWithAttributedString(attributed)
        var advances: [CGFloat] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            var values = [CGSize](repeating: .zero, count: count)
            CTRunGetAdvances(run, CFRange(location: 0, length: count), &values)
            advances.append(contentsOf: values.map { $0.width })
        }
        // Ligatures would merge glyphs and break the one-glyph-per-character placement.
        guard advances.count == text.count else {
            return text.map { _ in (advances.reduce(0, +)) / CGFloat(max(text.count, 1)) }
        }
        return advances
    }
}
