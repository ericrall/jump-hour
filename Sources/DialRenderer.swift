import AppKit
import CoreText

enum InkAlpha {
    static let numeral: CGFloat = 1.0
    static let hand: CGFloat = 1.0
    static let ring: CGFloat = 0.45
}

/// One ink per dial element. Template images ignore the RGB and keep the alpha, so the menu-bar
/// copy is drawn in black at these alphas and the system tints it.
struct DialInk {
    var numeral: NSColor
    var hand: NSColor
    var ring: NSColor

    static let template = DialInk(
        numeral: NSColor.black.withAlphaComponent(InkAlpha.numeral),
        hand: NSColor.black.withAlphaComponent(InkAlpha.hand),
        ring: NSColor.black.withAlphaComponent(InkAlpha.ring)
    )

    static let white = DialInk(
        numeral: NSColor.white.withAlphaComponent(InkAlpha.numeral),
        hand: NSColor.white.withAlphaComponent(InkAlpha.hand),
        ring: NSColor.white.withAlphaComponent(InkAlpha.ring)
    )

    static let label = DialInk(
        numeral: NSColor.labelColor,
        hand: NSColor.labelColor,
        ring: NSColor.labelColor.withAlphaComponent(InkAlpha.ring)
    )
}

/// Paints a `DialPlan`. This type no longer decides anything: the composer owns the geometry, and
/// both the menu-bar icon and (from the next step) the widget paint the same plan.
enum DialRenderer {
    // MARK: - Measurement

    /// Width and cap height of the hour numeral, as the icon's font draws it.
    static func measure(_ text: String, size: CGFloat, twoDigit: Bool,
                        metrics: DialMetrics) -> (width: CGFloat, capHeight: CGFloat) {
        let font = numeralFont(size: size, twoDigit: twoDigit, metrics: metrics)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .kern: metrics.numeralTrackingEm * size,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        // The rounded face has no condensed width; its two-digit numerals are condensed
        // geometrically, in the same proportion the standard face's condensed width is narrower.
        let condense = (metrics.numeralRounded && twoDigit) ? metrics.roundedCondenseFraction : 1
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading)) * condense
        return (width, font.capHeight)
    }

    static func numeralFont(size: CGFloat, twoDigit: Bool, metrics: DialMetrics) -> NSFont {
        let raw = metrics.numeralRounded
            ? min(metrics.numeralWeight + metrics.numeralRoundedWeightOffset, 0.62)
            : metrics.numeralWeight
        let weight = NSFont.Weight(rawValue: raw)
        if metrics.numeralRounded {
            // The rounded face has no condensed width, and passing one to `systemFont` drops the
            // weight trait (it resolves to Regular). Ask for the weight alone, swap the design,
            // and condense the two-digit glyphs geometrically instead.
            let base = NSFont.systemFont(ofSize: size, weight: weight)
            guard let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
            return NSFont(descriptor: descriptor, size: size) ?? base
        }
        // Condensed keeps the cap height of a big numeral without the width of two full-width
        // digits — the width is what was hiding the hand.
        return NSFont.systemFont(ofSize: size, weight: weight,
                                 width: twoDigit ? .condensed : .standard)
    }

    static func numeralFont(plan: DialPlan) -> NSFont {
        var metrics = DialMetrics.standard
        metrics.numeralRounded = plan.numeralRounded
        metrics.numeralWeight = plan.numeralWeight
        return numeralFont(size: plan.numeralSize, twoDigit: plan.twoDigitHour, metrics: metrics)
    }

    // MARK: - Painting

    /// Paints a plan in the context's current coordinate space (origin bottom-left, +y up).
    static func paint(plan: DialPlan, in context: NSGraphicsContext, ink: DialInk,
                      hourText: String, drawsHand: Bool = true) {
        let cg = context.cgContext
        let center = CGPoint(x: plan.side / 2, y: plan.side / 2)
        let theta = plan.minuteFraction * 2 * .pi
        let ux = sin(theta)
        let uy = cos(theta)
        cg.saveGState()

        switch plan.inkMode {
        case .knockout:
            // Solid disc, then the numeral and the hand's slot punched out of it.
            let disc = plan.reach.discRadius
            cg.setFillColor(ink.numeral.cgColor)
            cg.fillEllipse(in: CGRect(x: center.x - disc, y: center.y - disc,
                                      width: disc * 2, height: disc * 2))
            // No clip to the disc: the slot must be free to run past the rim and break the
            // silhouette. Nothing else is drawn in clear outside the disc.
            cg.saveGState()
            cg.setBlendMode(.clear)
            if drawsHand {
                drawHand(plan, in: cg, center: center, ux: ux, uy: uy, color: ink.hand)
            }
            if let bead = plan.bead {
                drawBead(bead, in: cg, center: center, ux: ux, uy: uy, color: ink.hand,
                         side: plan.side)
            }
            cg.restoreGState()
            // Ink stroke around the numeral: invisible on the disc, but it interrupts the slot so
            // the hand and the number never run together. Clipped to the disc because CoreText's
            // mitre join throws a hairline past a sharp glyph corner.
            cg.setBlendMode(.normal)
            cg.saveGState()
            cg.addEllipse(in: CGRect(x: center.x - disc, y: center.y - disc,
                                     width: disc * 2, height: disc * 2))
            cg.clip()
            drawNumeral(hourText, in: cg, at: center, plan: plan, color: ink.numeral,
                        pass: .inkOutline, width: plan.halo)
            cg.restoreGState()
            cg.setBlendMode(.clear)
            drawNumeral(hourText, in: cg, at: center, plan: plan, color: ink.numeral,
                        pass: .fill, width: 0)
            cg.setBlendMode(.normal)

        case .ink:
            if plan.reach.showsRing {
                let radius = plan.reach.ringRadius
                let width = plan.reach.ringWidth
                cg.setStrokeColor(ink.ring.cgColor)
                cg.setLineWidth(width)
                cg.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                            width: radius * 2, height: radius * 2))
            }
            if drawsHand {
                drawHand(plan, in: cg, center: center, ux: ux, uy: uy, color: ink.hand)
            }
            if let bead = plan.bead {
                drawBead(bead, in: cg, center: center, ux: ux, uy: uy, color: ink.hand,
                         side: plan.side)
            }
            // An emerging hand runs under the numeral, so the digit's clear outline is what puts
            // the gap between the two: without it the hand's ink starts flush against the glyph.
            if plan.hand?.strategy == .emerge {
                cg.saveGState()
                cg.setBlendMode(.clear)
                if plan.reach.showsRing {
                    let clipRadius = plan.reach.ringRadius - plan.reach.ringWidth / 2
                    cg.addEllipse(in: CGRect(x: center.x - clipRadius, y: center.y - clipRadius,
                                             width: clipRadius * 2, height: clipRadius * 2))
                    cg.clip()
                }
                drawNumeral(hourText, in: cg, at: center, plan: plan, color: ink.numeral,
                            pass: .clearOutline, width: plan.halo)
                cg.restoreGState()
            }
            drawNumeral(hourText, in: cg, at: center, plan: plan, color: ink.numeral,
                        pass: .fill, width: 0)
        }

        cg.restoreGState()
    }

    // MARK: - Pieces

    private enum NumeralPass {
        case fill
        case clearOutline
        case inkOutline
    }

    private static func drawHand(_ plan: DialPlan, in cg: CGContext, center: CGPoint,
                                 ux: CGFloat, uy: CGFloat, color: NSColor) {
        guard let hand = plan.hand else { return }
        if hand.fit == .degenerate {
            // No room between the numeral and the rim: mark the minute with a tick at the rim
            // rather than a stub pressed against the digits.
            drawRimTick(plan, in: cg, center: center, ux: ux, uy: uy,
                        width: hand.width, color: color)
            return
        }
        let base = CGPoint(x: center.x + ux * hand.base, y: center.y + uy * hand.base)
        let tip = CGPoint(x: center.x + ux * hand.tip, y: center.y + uy * hand.tip)
        cg.setFillColor(color.cgColor)
        cg.setStrokeColor(color.cgColor)
        switch hand.style {
        case .stem, .bar:
            cg.setLineWidth(hand.width)
            cg.setLineCap(.round)
            cg.move(to: base)
            cg.addLine(to: tip)
            cg.strokePath()

        case .taper, .softTaper:
            // A trapezoid plus a circle at each end, so the union has a round base and a round tip.
            let px = -uy
            let py = ux
            let baseHalf = hand.width / 2
            let tipHalf = max(0.01, hand.tipWidth / 2)
            let shape = CGMutablePath()
            shape.move(to: CGPoint(x: base.x + px * baseHalf, y: base.y + py * baseHalf))
            shape.addLine(to: CGPoint(x: tip.x + px * tipHalf, y: tip.y + py * tipHalf))
            shape.addLine(to: CGPoint(x: tip.x - px * tipHalf, y: tip.y - py * tipHalf))
            shape.addLine(to: CGPoint(x: base.x - px * baseHalf, y: base.y - py * baseHalf))
            shape.closeSubpath()
            cg.addPath(shape)
            cg.fillPath()
            cg.fillEllipse(in: CGRect(x: base.x - baseHalf, y: base.y - baseHalf,
                                      width: baseHalf * 2, height: baseHalf * 2))
            cg.fillEllipse(in: CGRect(x: tip.x - tipHalf, y: tip.y - tipHalf,
                                      width: tipHalf * 2, height: tipHalf * 2))

        case .dot, .dash, .words:
            break   // planned as a bead or word-only hand
        }
    }

    /// A short radial tick ending at the frame's outer boundary.
    private static func drawRimTick(_ plan: DialPlan, in cg: CGContext, center: CGPoint,
                                    ux: CGFloat, uy: CGFloat, width: CGFloat, color: NSColor) {
        let theta = atan2(ux, uy)
        let outer = plan.reach.outer(theta) - plan.reach.gap
        let inner = max(0, outer - plan.side * 0.14)
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(width)
        cg.setLineCap(.round)
        cg.move(to: CGPoint(x: center.x + ux * inner, y: center.y + uy * inner))
        cg.addLine(to: CGPoint(x: center.x + ux * outer, y: center.y + uy * outer))
        cg.strokePath()
    }

    private static func drawBead(_ bead: BeadPlan, in cg: CGContext, center: CGPoint,
                                 ux: CGFloat, uy: CGFloat, color: NSColor, side: CGFloat) {
        let spot = CGPoint(x: center.x + ux * bead.orbit, y: center.y + uy * bead.orbit)
        cg.setFillColor(color.cgColor)
        switch bead.style {
        case .dot:
            cg.fillEllipse(in: CGRect(x: spot.x - bead.radius, y: spot.y - bead.radius,
                                      width: bead.radius * 2, height: bead.radius * 2))
        case .dash:
            // A radial tick: long axis along the hand's direction.
            let angle = atan2(uy, ux)
            cg.saveGState()
            cg.translateBy(x: spot.x, y: spot.y)
            cg.rotate(by: angle)
            let rect = CGRect(x: -bead.dashLength / 2, y: -bead.radius,
                              width: bead.dashLength, height: bead.radius * 2)
            cg.addPath(CGPath(roundedRect: rect, cornerWidth: bead.radius,
                              cornerHeight: bead.radius, transform: nil))
            cg.fillPath()
            cg.restoreGState()
        default:
            break
        }
    }

    private static func drawNumeral(
        _ hourText: String,
        in cg: CGContext,
        at center: CGPoint,
        plan: DialPlan,
        color: NSColor,
        pass: NumeralPass,
        width: CGFloat
    ) {
        drawText(hourText, in: cg, at: center, font: numeralFont(plan: plan),
                 kern: DialMetrics.standard.numeralTrackingEm * plan.numeralSize,
                 condense: plan.numeralCondense,
                 color: color, pass: pass, width: width)
    }

    /// Builds the combined vector outline path of `text` (condensed horizontally when requested)
    /// so numerals are positioned by their exact geometric bounding box with zero CoreText
    /// subpixel-quantization or vertical stem-hinting drift.
    static func glyphPath(_ text: String, font: NSFont, kern: CGFloat, condense: CGFloat) -> CGPath {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .kern: kern,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let combined = CGMutablePath()
        for runObject in CTLineGetGlyphRuns(line) as [AnyObject] {
            let run = runObject as! CTRun
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRangeMake(0, count), &glyphs)
            CTRunGetPositions(run, CFRangeMake(0, count), &positions)
            let runAttributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = (runAttributes[kCTFontAttributeName as String] as! CTFont?) ?? (font as CTFont)
            for index in 0..<count {
                guard let outline = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) else { continue }
                let transform = CGAffineTransform(translationX: positions[index].x, y: positions[index].y)
                combined.addPath(outline, transform: transform)
            }
        }
        guard condense != 1 else { return combined }
        var scale = CGAffineTransform(scaleX: condense, y: 1)
        return combined.copy(using: &scale) ?? combined
    }

    /// Draws text centred on its exact glyph-outline bounding box (`boundingBoxOfPath`) rather
    /// than CoreText's quantized baseline + `capHeight / 2`, so every digit sits pixel-centred
    /// horizontally and vertically inside the dial.
    private static func drawText(
        _ text: String,
        in cg: CGContext,
        at center: CGPoint,
        font: NSFont,
        kern: CGFloat,
        condense: CGFloat,
        color: NSColor,
        pass: NumeralPass,
        width: CGFloat
    ) {
        let path = glyphPath(text, font: font, kern: kern, condense: condense)
        let bounds = path.boundingBoxOfPath
        guard !bounds.isNull, !bounds.isEmpty else { return }

        cg.saveGState()
        cg.translateBy(x: center.x - bounds.midX, y: center.y - bounds.midY)
        cg.addPath(path)
        switch pass {
        case .fill:
            cg.setFillColor(color.cgColor)
            cg.fillPath()
        case .clearOutline:
            cg.setStrokeColor(color.cgColor)
            cg.setLineWidth(width)
            cg.setLineJoin(.round)
            cg.setLineCap(.round)
            cg.strokePath()
        case .inkOutline:
            cg.setFillColor(color.cgColor)
            cg.setStrokeColor(color.cgColor)
            cg.setLineWidth(width)
            cg.setLineJoin(.round)
            cg.setLineCap(.round)
            cg.drawPath(using: .fillStroke)
        }
        cg.restoreGState()
    }
}
