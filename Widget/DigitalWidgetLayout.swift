import CoreGraphics

/// Which half of the split digital clock a widget displays.
enum DigitalWidgetSide: String, Sendable {
    /// Hour digit(s) on the left tile, with optional colon dots on the right side.
    case hour
    /// Minute digits on the right tile, with optional colon dots on the left side.
    case minute
}

/// Internal layout dot mode shared across Hour and Minute faces.
enum DigitalDotsMode: String, Sendable {
    /// Outer arcs of both dots on the shared border (compensated for the widget gutter).
    case half
    /// Both full dots inside the tile's seam side.
    case full
    /// Top full dot only, inside the tile's seam side.
    case topDot
    /// Bottom full dot only, inside the tile's seam side.
    case bottomDot
    /// No colon dots; digits pull closer to the shared seam edge.
    case off
}

/// Colon dot options exposed on the Digital Hour widget.
enum ColonDots: String, CaseIterable, Sendable {
    case half
    case full
    case topDot
    case off

    var mode: DigitalDotsMode {
        switch self {
        case .half: return .half
        case .full: return .full
        case .topDot: return .topDot
        case .off: return .off
        }
    }
}

/// Colon dot options exposed on the Digital Minute widget.
enum MinuteColonDots: String, CaseIterable, Sendable {
    case half
    case bottomDot
    case off

    var mode: DigitalDotsMode {
        switch self {
        case .half: return .half
        case .bottomDot: return .bottomDot
        case .off: return .off
        }
    }
}

/// Pure geometry for the split digital clock widgets, in one shared virtual square (`designSide` ×
/// `designSide`). Every mode uses the exact same `designSide = 348` so digits never change size
/// across modes and both tiles always match cap height and baseline.
struct DigitalWidgetLayout {
    struct PlacedDigit {
        let digit: Character
        /// Left edge of the digit's ink, in virtual design coordinates.
        let x: CGFloat
        let width: CGFloat
        /// Position slot matching `MenuHeroClock` (0–1 for hours, 2–3 for minutes).
        let slot: Int
        /// Rotation in degrees around the glyph's ink centre.
        let tilt: CGFloat
        /// Calibrated per-slot nudge from `MenuHeroClock`.
        let offset: CGPoint
        /// Uses the lighter secondary tone of the palette.
        let isAlternate: Bool
        /// True for the right-hand digit of a two-digit pair (drawn in front with the overlap join).
        let isFront: Bool
    }

    /// Unified virtual square side in reference pixels across all dot modes.
    static let designSide: CGFloat = 348

    /// Matches `MenuHeroClock`'s design height and baseline, vertically centred inside `designSide`.
    static let heroDesignHeight: CGFloat = 272
    static let verticalOrigin: CGFloat = (designSide - heroDesignHeight) / 2
    static let baseline: CGFloat = verticalOrigin + 242

    /// Typography calibration mirrored from `MenuHeroClock.Tuning`.
    static let fontScale: CGFloat = 0.96
    static let widthScale: CGFloat = 0.9403
    static let strokeWidth: CGFloat = 1.4581
    static let tracking: CGFloat = HeroMetrics.tracking

    /// Seam clearances in virtual design pixels:
    /// - `halfSeamGap`: distance from the digit group's inner ink edge to the split edge (`half` mode).
    /// - `halfDotOffset`: how far past the tile border each `half` dot's centre sits, calibrated to
    ///   the live ~8.5 pt widget gutter so the two outer arcs complete into round circles.
    /// - `fullEdgePad`: margin between an in-tile dot's outer edge and the tile border.
    /// - `fullDotGap`: preferred distance from the digits' inner edge to an in-tile dot's centre.
    /// - `minOuterMargin`: safety floor on the outer edge so widest two-digit pairs never clip at
    ///   the unified 348 scale.
    /// - `offHourSeamGap` / `offMinuteSeamGap`: tighter seam gap when dots are off so digits sit
    ///   closer to the middle of the two-tile pair.
    static let halfSeamGap: CGFloat = 18
    static let halfDotOffset: CGFloat = 8.5
    static let fullEdgePad: CGFloat = 10
    static let fullDotGap: CGFloat = 16
    static let minOuterMargin: CGFloat = 14
    static let offHourSeamGap: CGFloat = 14
    static let offMinuteSeamGap: CGFloat = 15

    /// Colon pearl geometry mirrored from `MenuHeroClock.Tuning`.
    static let orbRadius: CGFloat = 27.7227
    static let orbYPositions: [CGFloat] = [
        verticalOrigin + 86 - 0.5279,
        verticalOrigin + 181 + 4.9519,
    ]
    static let highlightDX: CGFloat = -7
    static let highlightDY: CGFloat = -7
    static let highlightAlpha: CGFloat = 0.0184
    static let highlightRadiusScale: CGFloat = 0.7693

    /// Per-slot tilts and nudges from `MenuHeroClock.Tuning`: slots 0–1 hours, 2–3 minutes.
    static let positionTilts: [CGFloat] = [-4.614, 0.85, 3.835, 2]
    static let positionOffsets: [CGPoint] = [
        CGPoint(x: 1.854, y: 0.046),
        CGPoint(x: 2.371, y: -1.286),
        CGPoint(x: -2.967, y: 0.193),
        CGPoint(x: 0.072, y: 0.5),
    ]

    let side: DigitalWidgetSide
    let dots: DigitalDotsMode
    let digits: [PlacedDigit]
    let inkWidth: CGFloat
    /// Centres of the colon pearls in virtual design coordinates (0, 1, or 2 entries).
    let orbCentres: [CGPoint]

    static func make(side: DigitalWidgetSide, text: String, dots: DigitalDotsMode = .half,
                     width: (Character) -> CGFloat) -> DigitalWidgetLayout {
        let characters = Array(text).filter { $0.isNumber }
        var raw: [(digit: Character, x: CGFloat, width: CGFloat)] = []
        var cursor: CGFloat = 0
        for digit in characters {
            let digitWidth = width(digit)
            raw.append((digit, cursor, digitWidth))
            cursor += HeroMetrics.advance(digit) + tracking
        }
        let inkWidth = raw.last.map { $0.x + $0.width } ?? 0

        let originX: CGFloat
        let slotBase: Int
        let orbCentres: [CGPoint]

        switch (side, dots) {
        case (.hour, .half):
            originX = designSide - halfSeamGap - inkWidth
            slotBase = 0
            orbCentres = orbYPositions.map { CGPoint(x: designSide + halfDotOffset, y: $0) }
        case (.minute, .half):
            originX = halfSeamGap
            slotBase = 2
            orbCentres = orbYPositions.map { CGPoint(x: -halfDotOffset, y: $0) }
        case (.hour, .full):
            let orbX = designSide - fullEdgePad - orbRadius
            originX = max(minOuterMargin, orbX - fullDotGap - inkWidth)
            slotBase = 0
            orbCentres = orbYPositions.map { CGPoint(x: orbX, y: $0) }
        case (.hour, .topDot):
            let orbX = designSide - fullEdgePad - orbRadius
            originX = max(minOuterMargin, orbX - fullDotGap - inkWidth)
            slotBase = 0
            orbCentres = [CGPoint(x: orbX, y: orbYPositions[0])]
        case (.hour, .bottomDot):
            let orbX = designSide - fullEdgePad - orbRadius
            originX = max(minOuterMargin, orbX - fullDotGap - inkWidth)
            slotBase = 0
            orbCentres = [CGPoint(x: orbX, y: orbYPositions[1])]
        case (.minute, .full):
            let orbX = fullEdgePad + orbRadius
            originX = min(designSide - minOuterMargin - inkWidth, orbX + fullDotGap)
            slotBase = 2
            orbCentres = orbYPositions.map { CGPoint(x: orbX, y: $0) }
        case (.minute, .topDot):
            let orbX = fullEdgePad + orbRadius
            originX = min(designSide - minOuterMargin - inkWidth, orbX + fullDotGap)
            slotBase = 2
            orbCentres = [CGPoint(x: orbX, y: orbYPositions[0])]
        case (.minute, .bottomDot):
            let orbX = fullEdgePad + orbRadius
            originX = min(designSide - minOuterMargin - inkWidth, orbX + fullDotGap)
            slotBase = 2
            orbCentres = [CGPoint(x: orbX, y: orbYPositions[1])]
        case (.hour, .off):
            originX = designSide - offHourSeamGap - inkWidth
            slotBase = 0
            orbCentres = []
        case (.minute, .off):
            originX = offMinuteSeamGap
            slotBase = 2
            orbCentres = []
        }

        let placed = raw.enumerated().map { index, item in
            let slot = min(slotBase + index, positionTilts.count - 1)
            return PlacedDigit(
                digit: item.digit,
                x: originX + item.x,
                width: item.width,
                slot: slot,
                tilt: positionTilts[slot],
                offset: positionOffsets[slot],
                isAlternate: index % 2 == 1,
                isFront: index > 0
            )
        }

        return DigitalWidgetLayout(
            side: side,
            dots: dots,
            digits: placed,
            inkWidth: inkWidth,
            orbCentres: orbCentres
        )
    }

    /// Round-bottomed digits overshoot the baseline slightly, matching `MenuHeroClock`.
    static func overshoot(_ digit: Character) -> CGFloat {
        "023689".contains(digit) ? 2 : 0
    }
}
