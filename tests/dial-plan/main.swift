import AppKit
import CoreText
import Foundation

// Conformance gate for the dial composition. The icon and the widget both paint a `DialPlan`;
// this suite proves the plan's invariants over the whole style matrix, so a defect like a halo
// slicing the hand or a bead drifting to a corner fails here instead of on the menu bar.
//
// The widget backend joins this matrix in a later step (the parity checks are marked below).

var failed = 0
func check(_ ok: Bool, _ name: String) {
    if ok {
        print("ok   \(name)")
    } else {
        print("FAIL \(name)")
        failed += 1
    }
}

let tokens = DialMetrics.standard

/// Mirrors the icon painter's numeral font, so the plan is measured the way it will be drawn.
func measure(_ text: String, _ size: CGFloat, _ twoDigit: Bool) -> (width: CGFloat, capHeight: CGFloat) {
    let weight = NSFont.Weight(rawValue: tokens.numeralWeight)
    let font = twoDigit
        ? NSFont.systemFont(ofSize: size, weight: weight, width: .condensed)
        : NSFont.systemFont(ofSize: size, weight: weight)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .kern: tokens.numeralTrackingEm * size,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    return (width, font.capHeight)
}

func face(_ side: CGFloat, _ text: String, _ minute: CGFloat,
          _ frame: DialFrame, _ ink: DialInkMode, _ hand: DialHand) -> DialFace {
    DialFace(side: side, hourText: text, minuteFraction: minute, frame: frame, inkMode: ink,
             hand: hand, showsRing: frame == .circle || (frame == .disc && ink == .knockout),
             tokens: tokens, beadRadiusFraction: 0.075, measure: measure)
}

let frames: [(DialFrame, DialInkMode)] = [(.none, .ink), (.circle, .ink), (.disc, .knockout)]
let hands: [DialHand] = [.stem, .bar, .taper, .softTaper, .dot, .dash]
let hours = ["12", "1"]
let side: CGFloat = 22
let gap = side * tokens.tileHandGapFraction
let gapToNumeral = tokens.numeralHandGap * side

// ---------------------------------------------------------------- invariants

var checked = 0
for (frame, ink) in frames {
    for text in hours {
        for hand in hands {
            for step in 0..<36 {
                let minute = CGFloat(step) / 60
                let plan = DialComposer.plan(face(side, text, minute, frame, ink, hand))
                let theta = minute * 2 * .pi
                checked += 1

                if hand.isBead {
                    guard let bead = plan.bead, plan.hand == nil else {
                        check(false, "\(frame) \(ink) \(hand): bead planned")
                        continue
                    }
                    check(bead.orbit > 0 && bead.orbit + bead.radius <= plan.reach.outer(theta) + 0.001,
                          "\(frame) \(hand) at \(step): bead inside the frame")
                    let expected = tokens.beadOrbitFraction.map { side * $0 }
                        ?? (plan.reach.outer(theta) - bead.radius - plan.reach.gap)
                    check(abs(bead.orbit - expected) < 0.001,
                          "\(frame) \(hand) at \(step): bead rides its orbit")
                    continue
                }

                guard let stem = plan.hand else {
                    check(false, "\(frame) \(ink) \(hand): stem planned")
                    continue
                }
                let cap = stem.width / 2
                let block = FrameReach.roundedRectEdge(
                    dirX: abs(sin(theta)), dirY: abs(cos(theta)),
                    halfWidth: plan.numeralWidth / 2, halfHeight: plan.numeralCapHeight / 2,
                    radius: 0)

                switch stem.strategy {
                case .standOff:
                    let clearance = (max(plan.halo / 2, side * tokens.blockMarginFraction)
                                     + gapToNumeral) * tokens.handClearanceScale
                    let required = block + clearance + cap
                    check(stem.base >= required - 0.001,
                          "\(frame) at \(step): stand-off hand starts outside the numeral's halo")
                case .emerge:
                    check(abs(stem.base - tokens.handInnerRadius * side) < 0.001,
                          "\(frame) at \(step): emerging hand starts under the numeral")
                }

                // A degenerate hand is drawn as a rim tick, not from this band.
                if stem.fit == .fits {
                    if ink == .ink {
                        check(plan.handReach(theta) <= plan.reach.outer(theta) - gap + 0.001,
                              "\(frame) at \(step): hand ink stays inside the tile")
                    } else {
                        // The filled style's slot cuts through the disc's edge and out.
                        check(plan.handReach(theta) >= plan.reach.outer(theta) - 0.001,
                              "disc at \(step): slot reaches the disc's edge")
                        check(plan.handReach(theta) <= plan.reach.outer(theta) + stem.width + 0.001,
                              "disc at \(step): slot stops within one hand width of the edge")
                    }
                    let inner = plan.reach.inner(theta)
                    // The filled disc's slot is meant to cross the rim; the ring's is not.
                    if inner > 0 && plan.frame != .disc {
                        check(plan.handReach(theta) <= inner + 0.001,
                              "\(frame) at \(step): hand ink stays inside the frame")
                    }
                    check(stem.band >= plan.minHandBand - 0.001,
                          "\(frame) at \(step): hand is at least the minimum length")
                }
            }
        }
    }
}

// ---------------------------------------------------------------- the requested shape

func planFor(_ text: String, _ minute: CGFloat, _ frame: DialFrame, _ hand: DialHand) -> DialPlan {
    DialComposer.plan(face(side, text, minute, frame, .ink, hand))
}

let hour = planFor("12", 0, .none, .stem)
check(abs(hour.handReach(0) / side - (0.5 - tokens.tileHandGapFraction)) < 0.005,
      "no frame, 12 o'clock: ink stops one gap inside the tile edge")
let diagonal = planFor("12", 7.5 / 60, .none, .stem)
check(abs(diagonal.handReach(7.5 / 60 * 2 * .pi) / side - 0.60) < 0.005,
      "no frame, 45 degrees: ink reaches 0.60 of the tile")

// A hand that cannot fit must be reported, never drawn as a stub. A deliberately enormous
// numeral forces the fitter to the bottom of its ladder.
var hugeTokens = tokens
hugeTokens.numeralFontSize = 1.6
hugeTokens.numeralFontSizeTwoDigit = 1.7
let huge = DialComposer.plan(DialFace(side: side, hourText: "12", minuteFraction: 0.5,
                                      frame: .none, inkMode: .ink, hand: .stem,
                                      showsRing: false, tokens: hugeTokens,
                                      beadRadiusFraction: 0.075, measure: measure))
check(huge.numeralSize <= hugeTokens.numeralFontSizeTwoDigit * side,
      "fitting never grows the numeral past its token")
check(huge.hand?.fit == .degenerate,
      "a hand with no room is reported degenerate")

// One type size in every setting: the circle, the disc and the bare tile draw the same numeral.
for text in ["1", "12"] {
    let sizes = frames.map { frame -> CGFloat in
        DialComposer.plan(face(side, text, 0.3, frame.0, frame.1, .stem)).numeralSize
    }
    check(sizes.dropFirst().allSatisfy { abs($0 - sizes[0]) < 1e-9 },
          "the numeral size is the same in every setting for \(text) (got \(sizes))")
}

print(checked == 0 ? "FAIL nothing was checked" : "checked \(checked) plans")
if failed > 0 {
    print("FAILED \(failed)")
    exit(1)
}
print("all dial-plan checks passed")
