import CoreGraphics
import Foundation

/// The dial as a composition, not a bag of special cases.
///
/// The menu-bar icon and the widget draw the same face at different sizes, but until now each
/// backend carried its own copy of the geometry: the icon estimated the numeral's block from em
/// fractions, the widget measured it; the icon had a square-bound hand, the widget a ring-slot
/// bead; and every new option added another flag (`squareBoundHand`, `knocksOutHalo`, tile gaps)
/// whose interactions only showed up as visual defects.
///
/// This file is the single place where the face is *decided*. A backend supplies a `DialFace`
/// (what to draw) and a way to measure the numeral; `DialComposer` returns a `DialPlan` (where
/// everything goes). Backends only paint.
///
/// The rules the plan guarantees, for every minute, digit count and style:
///
/// - the hand starts outside the numeral's measured block, so no knockout can slice its base;
/// - the hand ends inside the frame's inner edge, so no boundary can cut its tip;
/// - a hand that cannot fit gets a bounded numeral shrink first (`numeralLadder`), and if it
///   still cannot fit the plan says so (`HandPlan.degenerate`) instead of drawing a fragment;
/// - beads and dashes ride the ring slot, not the frame's edge, so they never drift to a corner.

// MARK: - Vocabulary

/// The hand shapes, one vocabulary for both surfaces.
enum DialHand: String, CaseIterable, Sendable {
    /// Uniform, round-capped stem — the menu-bar default.
    case stem
    /// The widget's name for the same uniform stem.
    case bar
    /// Narrows toward the rim.
    case taper
    /// Narrows gently, ending in a broad round tip.
    case softTaper
    /// A bead on the ring slot.
    case dot
    /// A short radial tick on the ring slot.
    case dash
    /// The minute written out in words centered at the minute position (no drawn stem or bead).
    case words

    var isBead: Bool { self == .dot || self == .dash }

    /// Widths as multiples of the surface's own hand width, so the icon and the widget keep their
    /// own proportions: the stem is uniform, the tapers start wider and end narrower.
    var widths: (base: CGFloat, tip: CGFloat) {
        switch self {
        case .stem, .bar: return (1.0, 1.0)
        case .taper: return (1.267, 0.293)      // 0.095 / 0.022 of a 0.075 stem
        case .softTaper: return (1.133, 0.560)  // 0.085 / 0.042
        case .dot, .dash, .words: return (0, 0)
        }
    }
}

/// What bounds the face.
enum DialFrame: Sendable {
    /// No drawn frame: the rounded tile is the boundary.
    case none
    /// The circle is the frame; the hand stops at its inner edge.
    case circle
    /// A solid disc; numeral and hand are knocked out of it.
    case disc
}

/// How ink is laid down.
enum DialInkMode: Sendable {
    /// Glyphs and hand in ink on a transparent tile (the menu-bar template, the widget plate).
    case ink
    /// A solid disc with the numeral and the hand's slot knocked out of it.
    case knockout
}

/// Measures the hour numeral at a given em size. The icon measures with CoreText/NSFont, the
/// widget with its resolved SwiftUI text; the composer only needs width and cap height.
typealias NumeralMeasure = (_ text: String, _ size: CGFloat, _ twoDigit: Bool) -> (width: CGFloat, capHeight: CGFloat)

/// Inputs: everything that distinguishes one face from another.
struct DialFace {
    var side: CGFloat
    var hourText: String
    var minuteFraction: CGFloat
    var frame: DialFrame
    var inkMode: DialInkMode
    var hand: DialHand
    /// Whether the ring stroke is drawn. Only meaningful for `.circle` (always) and `.disc`.
    var showsRing: Bool = true
    var tokens: DialMetrics = .standard
    /// Bead radius as a fraction of the side; the icon's colour bead is larger than the widget's.
    var beadRadiusFraction: CGFloat = 0.075
    var measure: NumeralMeasure
}

// MARK: - Frame boundary

/// The only place that knows how far the face reaches in a given direction.
struct FrameReach {
    let side: CGFloat
    let frame: DialFrame
    let showsRing: Bool
    let tokens: DialMetrics

    var ringRadius: CGFloat { tokens.ringRadius * side }
    var ringWidth: CGFloat { tokens.ringWidth * side }
    var discRadius: CGFloat { tokens.filledDiscRadius * side }
    /// Space kept between the hand's round end and any drawn boundary.
    var gap: CGFloat { side * tokens.tileHandGapFraction }

    /// Distance along a ray to a rounded rectangle centred on the dial.
    static func roundedRectEdge(dirX: CGFloat, dirY: CGFloat,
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
        return min(edge, (-b + disc.squareRoot()) / (2 * a))
    }

    /// The no-frame boundary along a direction: the image's rounded tile for the icon, the plate's
    /// trim inner edge for the widget.
    func tileEdge(_ theta: CGFloat) -> CGFloat {
        let inset = side * tokens.tileInsetFraction
        let half = side / 2 - inset
        let radius = max(0, side * tokens.tileCornerRadiusFraction - inset)
        return Self.roundedRectEdge(dirX: abs(sin(theta)), dirY: abs(cos(theta)),
                                    halfWidth: half, halfHeight: half, radius: radius)
    }

    /// The ring slot: where beads and dashes sit, and where the widget's ring text runs.
    var ringSlot: CGFloat {
        switch frame {
        case .circle: return ringRadius
        case .none, .disc: return side * 0.40
        }
    }

    /// The inner boundary the hand must stay inside, or 0 when the frame has none.
    func inner(_ theta: CGFloat) -> CGFloat {
        switch frame {
        case .none: return 0
        case .circle:
            // The icon's circle is a drawn ring; the widget's is the plate's own edge (the system
            // masks the accessory), so its inner boundary is the trim's inner edge.
            return showsRing ? ringRadius - ringWidth / 2 : side / 2 - side * tokens.tileInsetFraction
        case .disc: return showsRing ? discRadius - ringWidth / 2 : discRadius
        }
    }

    /// The outer boundary that erases anything drawn past it, and that a bead rides.
    func outer(_ theta: CGFloat) -> CGFloat {
        switch frame {
        case .none: return tileEdge(theta)
        case .circle: return showsRing ? ringRadius + ringWidth / 2 : side / 2
        case .disc: return discRadius
        }
    }
}

// MARK: - Plan

/// How the hand relates to the numeral.
enum HandStrategy: Sendable, Equatable {
    /// The hand starts outside the numeral's block, so nothing can slice it. Used when no drawn
    /// frame would hide the cut (the rounded tile). The numeral may shrink to make room.
    case standOff
    /// The hand starts under the numeral and emerges past its knockout, with the frame ending it.
    /// Used by the circle and the disc, where the frame's edge is what the hand meets.
    case emerge
}

/// Why the plan could not place a hand between the numeral and the frame.
enum HandFit: Sendable, Equatable {
    /// Fits with room to spare.
    case fits
    /// The band is shorter than the minimum readable length; the painter draws a tick at the
    /// frame's inner edge instead of a fragment.
    case degenerate
}

struct HandPlan {
    var style: DialHand
    var strategy: HandStrategy
    /// Centre-line start.
    var base: CGFloat
    /// Centre-line end, inside the frame's inner edge.
    var tip: CGFloat
    var width: CGFloat
    var tipWidth: CGFloat
    var fit: HandFit

    /// Centre-line length.
    var band: CGFloat { tip - base }
}

struct BeadPlan {
    var style: DialHand
    /// Radius of the bead's centre (or the dash's centre) from the dial centre.
    var orbit: CGFloat
    /// Bead radius, or the dash's half thickness.
    var radius: CGFloat
    var dashLength: CGFloat
}

struct DialPlan {
    var side: CGFloat
    var frame: DialFrame
    var inkMode: DialInkMode
    var hourText: String
    var minuteFraction: CGFloat
    var twoDigitHour: Bool
    /// The rounded system face for the numeral, the weight it is set in, and the horizontal
    /// condense applied to the glyphs a two-digit hour.
    var numeralRounded: Bool
    var numeralWeight: CGFloat
    var numeralCondense: CGFloat

    /// Measured numeral.
    var numeralSize: CGFloat
    var numeralWidth: CGFloat
    var numeralCapHeight: CGFloat
    /// The glyph block the hand must clear, centred on the dial.
    var numeralRect: CGRect
    /// Clear separation around the glyphs in the knockout style.
    var halo: CGFloat
    /// Minimum readable hand length, cap to cap.
    var minHandBand: CGFloat

    var reach: FrameReach
    var hand: HandPlan?
    var bead: BeadPlan?

    /// Visible reach of the hand's ink from the centre (cap included), or 0 for beads.
    func handReach(_ theta: CGFloat) -> CGFloat {
        guard let hand else { return 0 }
        switch hand.style {
        case .dot, .dash, .words: return bead.map { $0.orbit + $0.radius } ?? 0
        default: return hand.tip + hand.width / 2
        }
    }
}

// MARK: - Composer

/// Turns a face into a plan, fitting the numeral if the hand would otherwise be a fragment.
enum DialComposer {
    /// Shortest readable stand-off hand, centre line, as a fraction of the side. A shorter band
    /// is reported as degenerate and the painters draw a tick at the rim instead.
    static let minHandBandFraction: CGFloat = 0.09
    /// Angles used to prove a candidate fits, not just the requested minute.
    static let checkAngles: Int = 36

    static func plan(_ face: DialFace) -> DialPlan {
        let twoDigit = face.hourText.count > 1
        let baseSize = (twoDigit ? face.tokens.numeralFontSizeTwoDigit : face.tokens.numeralFontSize) * face.side
        let reach = FrameReach(side: face.side, frame: face.frame,
                               showsRing: face.showsRing, tokens: face.tokens)
        let minBand = face.side * minHandBandFraction
        let strategy: HandStrategy = face.frame == .none ? .standOff : .emerge
        let gapToNumeral = face.tokens.numeralHandGap * face.side

        func compose(_ size: CGFloat) -> DialPlan {
            let measured = face.measure(face.hourText, size, twoDigit)
            let numeralRect = CGRect(x: (face.side - measured.width) / 2,
                                     y: (face.side - measured.capHeight) / 2,
                                     width: measured.width, height: measured.capHeight)
            let halo = face.tokens.numeralHaloEm * size
            let hand = handPlan(face: face, size: size, measured: measured, halo: halo,
                                reach: reach, minBand: minBand, gapToNumeral: gapToNumeral,
                                strategy: strategy)
            let bead = beadPlan(face: face, reach: reach)
            return DialPlan(side: face.side, frame: face.frame, inkMode: face.inkMode,
                            hourText: face.hourText, minuteFraction: face.minuteFraction,
                            twoDigitHour: twoDigit, numeralRounded: face.tokens.numeralRounded,
                            numeralWeight: face.tokens.numeralWeight,
                            numeralCondense: face.tokens.numeralRounded && twoDigit
                                ? face.tokens.roundedCondenseFraction : 1,
                            numeralSize: size, numeralWidth: measured.width,
                            numeralCapHeight: measured.capHeight, numeralRect: numeralRect,
                            halo: halo, minHandBand: minBand, reach: reach,
                            hand: hand, bead: bead)
        }

        return compose(baseSize)
    }

    // MARK: Pieces

    /// Distance from the centre to the numeral's glyph block, along a direction.
    static func frameBlockExit(measured: (width: CGFloat, capHeight: CGFloat), halo: CGFloat,
                               dirX: CGFloat, dirY: CGFloat) -> CGFloat {
        FrameReach.roundedRectEdge(dirX: dirX, dirY: dirY,
                                   halfWidth: measured.width / 2,
                                   halfHeight: measured.capHeight / 2,
                                   radius: 0) + halo / 2
    }

    private static func handPlan(face: DialFace, size: CGFloat,
                                 measured: (width: CGFloat, capHeight: CGFloat),
                                 halo: CGFloat, reach: FrameReach,
                                 minBand: CGFloat, gapToNumeral: CGFloat,
                                 strategy: HandStrategy,
                                 thetaOverride: CGFloat? = nil) -> HandPlan? {
        switch face.frame {
        case .none, .circle, .disc:
            break
        }
        guard !face.hand.isBead, face.hand != .words else {
            // Beads are planned separately; word-only hands draw no stem or bead.
            return nil
        }
        let theta = thetaOverride ?? face.minuteFraction * 2 * .pi
        let dirX = abs(sin(theta))
        let dirY = abs(cos(theta))
        let unit = face.tokens.handWidth * face.side
        let width = face.hand.widths.base * unit
        let tipWidth = face.hand.widths.tip * unit
        let cap = width / 2

        let base: CGFloat
        switch strategy {
        case .standOff:
            // Outside the glyph block, half its halo and the hand's own cap: nothing can slice it.
            let block = FrameReach.roundedRectEdge(dirX: dirX, dirY: dirY,
                                                   halfWidth: measured.width / 2,
                                                   halfHeight: measured.capHeight / 2,
                                                   radius: 0)
            // `halo` is the stroke width of the clear outline; half of it lies outside the glyph.
            // The widget clears a wider box around the number instead, so both contribute.
            let blockMargin = face.side * face.tokens.blockMarginFraction
            // The visible distance from the glyph to the hand's cap: half the halo (the widget's
            // cleared box instead) plus the numeral gap, scaled by the surface's token.
            let clearance = (max(halo / 2, blockMargin) + gapToNumeral) * face.tokens.handClearanceScale
            base = block + clearance + cap
        case .emerge:
            // The hand starts under the numeral; its visible part begins past the glyph's halo.
            base = face.tokens.handInnerRadius * face.side
        }

        let inner = reach.inner(theta)
        var tip: CGFloat
        if face.frame == .disc {
            // The slot runs straight through the disc's edge, opening the silhouette with a bite
            // the width of the hand: the cap starts at the rim and ends beyond it.
            tip = face.side * face.tokens.filledDiscRadius + cap
        } else {
            tip = inner > 0 ? inner - cap : reach.outer(theta) - reach.gap - cap
        }
        tip = max(tip, base)
        let fit: HandFit
        switch strategy {
        case .standOff:
            fit = tip - base >= minBand ? .fits : .degenerate
        case .emerge:
            // The frame ends the hand and the knockout may hide part of it behind the numeral;
            // that is the established look, not a degenerate one.
            fit = .fits
        }
        return HandPlan(style: face.hand, strategy: strategy, base: base, tip: tip, width: width,
                        tipWidth: tipWidth, fit: fit)
    }

    private static func beadPlan(face: DialFace, reach: FrameReach) -> BeadPlan? {
        guard face.hand.isBead else { return nil }
        let theta = face.minuteFraction * 2 * .pi
        let rim = reach.outer(theta)
        // A surface may pin the bead to its own circle (the square widget's numeral ring); by
        // default it rides just inside the frame's rim.
        func orbit(_ radius: CGFloat) -> CGFloat {
            if let pinned = face.tokens.beadOrbitFraction { return face.side * pinned }
            return max(0, rim - radius - reach.gap)
        }
        switch face.hand {
        case .dot:
            let radius = face.beadRadiusFraction * face.side
            return BeadPlan(style: .dot, orbit: orbit(radius), radius: radius, dashLength: 0)
        case .dash:
            let length = face.side * 0.135
            let thickness = face.side * 0.075
            let radius = thickness / 2
            return BeadPlan(style: .dash, orbit: orbit(radius), radius: radius, dashLength: length)
        default:
            return nil
        }
    }
}
