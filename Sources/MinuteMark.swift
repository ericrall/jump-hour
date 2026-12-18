import AppKit

/// What the minute looks like on a given face: the hand in the template, a cleared bead hole,
/// a painted bead, or a hand in the chosen colour. One rule for the menu bar and the panel's
/// preview, so they can never drift apart.
enum MinuteMark {
    struct Plan {
        /// The template image carries the hand itself.
        var drawsTemplateHand: Bool
        /// A bead cleared out of the filled disc.
        var invertBead: BeadPlan?
        /// A bead painted over the tinted template.
        var bead: MinuteDot?
        /// The hand painted in the chosen colour on the outline face, over the template.
        var hand: MinuteHandPaint?
        /// The filled face's coloured disc, drawn under the template with the digits cut out.
        var colorUnderlay: NSColor? = nil
    }

    /// `filled` is the face the mark is drawn on: only a disc can have a bead cleared from it.
    /// `barIsDark` says the template is tinted white: the filled disc is then white, so a colour
    /// mark has to be darkened to read against it.
    static func plan(prefs: Preferences, side: CGFloat, fraction: CGFloat,
                     filled: Bool, barIsDark: Bool = false, hourText: String) -> Plan {
        func ink(_ colour: NSColor) -> NSColor {
            self.ink(colour, filled: filled, barIsDark: barIsDark)
        }
        guard prefs.redDot else {
            if case .colour(let colour) = prefs.dotInk {
                if filled {
                    // The desired colour is a disc under the template. The underlay has the
                    // digits cut out; the template keeps the digits and hand cut out, so the
                    // colour shows through the hand slot only.
                    return Plan(drawsTemplateHand: true, invertBead: nil, bead: nil,
                                hand: nil, colorUnderlay: ink(colour))
                }
                // The outline face has no disc to cut, so the hand is painted over it.
                return Plan(drawsTemplateHand: false, invertBead: nil, bead: nil,
                            hand: handPaint(prefs: prefs, side: side, fraction: fraction,
                                            hourText: hourText, colour: ink(colour)),
                            colorUnderlay: nil)
            }
            return Plan(drawsTemplateHand: true, invertBead: nil, bead: nil, hand: nil)
        }

        guard let bead = rimBead(prefs: prefs, side: side, fraction: fraction) else {
            return Plan(drawsTemplateHand: false, invertBead: nil, bead: nil, hand: nil)
        }
        let inverted: Bool
        if case .invert = prefs.dotInk { inverted = true } else { inverted = false }
        if inverted && filled {
            return Plan(drawsTemplateHand: false, invertBead: bead, bead: nil, hand: nil)
        }
        let beadInk: MinuteDot.Ink
        if case .colour(let colour) = prefs.dotInk {
            beadInk = .colour(ink(colour))
        } else {
            beadInk = prefs.dotInk
        }
        return Plan(drawsTemplateHand: false, invertBead: nil,
                    bead: MinuteDot(plan: bead, fraction: fraction, ink: beadInk), hand: nil)
    }

    /// A coloured mark on a white disc needs a darker ink; everywhere else the colour is kept.
    static func ink(_ colour: NSColor, filled: Bool, barIsDark: Bool) -> NSColor {
        guard filled, barIsDark, let c = colour.usingColorSpace(.sRGB) else { return colour }
        let dark = InkContrast.darkened(red: c.redComponent, green: c.greenComponent,
                                        blue: c.blueComponent)
        return NSColor(srgbRed: dark.red, green: dark.green, blue: dark.blue, alpha: 1)
    }

    /// Whether a bar draws white ink: the template's tint follows the appearance.
    static func isDark(_ appearance: NSAppearance?) -> Bool {
        appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// The bead's geometry, from the same composition the dial uses. The orbit is pinned to the
    /// circle around the numeral so a bead never drifts towards a corner.
    static func rimBead(prefs: Preferences, side: CGFloat, fraction: CGFloat) -> BeadPlan? {
        var tokens = metrics(prefs: prefs)
        tokens.beadOrbitFraction = 0.375
        let face = DialFace(side: side, hourText: "", minuteFraction: fraction,
                            frame: .circle, inkMode: .ink, hand: .dot,
                            showsRing: true, tokens: tokens,
                            beadRadiusFraction: tokens.beadRadiusFraction,
                            measure: { text, size, twoDigit in
                                DialRenderer.measure(text, size: size, twoDigit: twoDigit,
                                                     metrics: tokens)
                            })
        return DialComposer.plan(face).bead
    }

    /// The dial's tokens as the menu bar draws them.
    static func metrics(prefs: Preferences) -> DialMetrics {
        var metrics = DialMetrics.standard
        metrics.numeralRounded = prefs.roundedNumber
        metrics.numeralWeight = prefs.numberWeight.weight
        return metrics
    }

    private static func handPaint(prefs: Preferences, side: CGFloat, fraction: CGFloat,
                                  hourText: String, colour: NSColor) -> MinuteHandPaint? {
        let tokens = metrics(prefs: prefs)
        let face = DialFace(side: side, hourText: hourText, minuteFraction: fraction,
                            frame: .none, inkMode: .ink, hand: .stem,
                            showsRing: false, tokens: tokens,
                            beadRadiusFraction: tokens.beadRadiusFraction,
                            measure: { text, size, twoDigit in
                                DialRenderer.measure(text, size: size, twoDigit: twoDigit,
                                                     metrics: tokens)
                            })
        let plan = DialComposer.plan(face)
        guard let hand = plan.hand else { return nil }
        let theta = fraction * 2 * .pi
        var base = hand.base
        var tip = hand.tip
        if hand.fit == .degenerate {
            let outer = plan.reach.outer(theta) - plan.reach.gap
            base = max(0, outer - side * 0.14)
            tip = outer
        }
        return MinuteHandPaint(base: base, tip: tip, width: hand.width, fraction: fraction,
                               color: colour)
    }
}
