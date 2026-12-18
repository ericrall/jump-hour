import CoreGraphics

/// Every dimension of the dial is a fraction of its side length `S`, so the 22 pt
/// menu-bar icon and the macOS widget draw the same face at different sizes.
/// `DialMetrics` is a value type so the design can be swept without rebuilding.
struct DialMetrics {
    /// The circle the hour numeral sits in and the minute hand crosses.
    var ringRadius: CGFloat = 0.460
    var ringWidth: CGFloat = 0.072

    /// Hour numeral, in ems of S, for one digit. 0.615 at S = 22 pt is 13.5 pt type.
    var numeralFontSize: CGFloat = 0.615
    /// Two digits are nearly as wide as the hand's whole reach, so they are set CONDENSED (see
    /// `DialRenderer.numeralFont`) at a slightly larger em than one digit: the cap height matches
    /// the one-digit numeral while the glyphs stay narrow enough for the hand to clear them.
    var numeralFontSizeTwoDigit: CGFloat = 0.62
    var numeralTrackingEm: CGFloat = -0.02
    /// NSFont.Weight raw value: 0 regular, 0.3 semibold, 0.4 bold, 0.56 heavy.
    var numeralWeight: CGFloat = 0.4
    /// The rounded system face instead of the default one.
    var numeralRounded: Bool = false
    /// The rounded face has no condensed width, so two digits are condensed geometrically to
    /// match the standard face's condensed width (0.80 of normal).
    var roundedCondenseFraction: CGFloat = 0.80
    /// SF Rounded's stems are optically thinner than the default face at the same nominal
    /// weight, so its weight is shifted up by one step to look the same.
    var numeralRoundedWeightOffset: CGFloat = 0.16

    /// The minute hand occupies the OUTER HALF of the radius (from half the outer
    /// radius to the rim), still under the numeral. It stays long enough to read, but
    /// no longer reaches the counters of a digit or the gap between two digits, which
    /// was where the hand used to show through the number.
    var handInnerRadius: CGFloat = 0.24
    var handOuterRadius: CGFloat = 0.445
    var handWidth: CGFloat = 0.111
    /// Corner rounding of the tile the no-frame hand is bound by, as a fraction of the side.
    /// With the hand gap below, 0.21 puts the diagonal hand's ink at 0.60 of the tile — between
    /// the circle's edge and the corner — while the cardinals stop one gap short of the edge.
    /// A widget overrides it to 0.16 so the hand stops at its plate's trim instead.
    var tileCornerRadiusFraction: CGFloat = 0.21
    /// How far the no-frame boundary sits inside the image edge: 0 for the icon, the widget's trim
    /// margin for the widget.
    var tileInsetFraction: CGFloat = 0
    /// Breathing room between the hand's round end and the boundary, so its cap is never sliced
    /// flat.
    var tileHandGapFraction: CGFloat = 0.02
    /// Extra clearance between the numeral's glyph block and the hand's base, as a fraction of the
    /// side. The widget clears a box around the number; the icon relies on the halo alone.
    var blockMarginFraction: CGFloat = 0
    /// Where a bead rides, as a fraction of the side. Unset means the frame's rim; the square
    /// widget pins it to the circle around the numeral instead, because its plate has corners.
    var beadOrbitFraction: CGFloat?
    /// Bead radius as a fraction of the side: the icon's colour bead is the larger of the two.
    var beadRadiusFraction: CGFloat = 0.105
    /// How much of the glyph-to-hand clearance is used: 1 keeps the full halo/gap, 0.5 brings the
    /// hand halfway back towards the numeral.
    var handClearanceScale: CGFloat = 0.5

    /// A clear stroke around the numeral (percent of the font size) that cuts the hand
    /// back from the glyphs: the stroke reads as an outline because it is knocked out of
    /// the hand, which is the only way to outline monochrome template ink.
    var numeralHaloEm: CGFloat = 0.17


    /// The disc used by the filled (inverted) icon: solid ink, numeral and hand knocked
    /// out of it.
    var filledDiscRadius: CGFloat = 0.478

    /// Minimum clearance between the numeral's ink and the hand's inner cap, as a
    /// fraction of S: 0.014 x 22 pt = 0.31 pt — close, never touching. Asserted by
    /// tests/render-sheet.
    var numeralHandGap: CGFloat = 0.013

    /// Widest-numeral-first: the worst case is "08" at 3:00/9:00, where the hand is
    /// horizontal and level with the widest part of the digits.
    static let standard = DialMetrics()

    /// The WidgetKit widget: a ~158 pt tile with more room than the 22 pt icon, so the
    /// circle is a touch tighter and the number a touch larger.
    static var widget: DialMetrics {
        var m = DialMetrics()
        m.ringRadius = 0.470
        m.ringWidth = 0.050
        m.numeralFontSize = 0.46
        m.numeralFontSizeTwoDigit = 0.42
        m.handInnerRadius = 0.231
        m.handOuterRadius = 0.462
        m.handWidth = 0.075
        // The widget draws a plate and trims a margin off it; the hand's boundary is that trim's
        // inner edge, and the numeral gets a cleared box wider than its glyphs.
        m.tileInsetFraction = 0.030
        m.tileCornerRadiusFraction = 0.16
        m.tileHandGapFraction = 0.006
        m.blockMarginFraction = 0.030
        m.beadOrbitFraction = 0.375
        m.beadRadiusFraction = 0.075
        m.numeralHaloEm = 0
        m.numeralHandGap = 0
        return m
    }

    /// The lock-screen accessory: a smaller number inside the system's circle.
    static var accessory: DialMetrics {
        var m = DialMetrics.widget
        m.numeralFontSize = 0.38
        m.numeralFontSizeTwoDigit = 0.34
        return m
    }
}
