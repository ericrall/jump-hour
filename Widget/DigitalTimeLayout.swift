import CoreGraphics

/// Layout mode for the `.systemSmall` (square) Digital Time widget.
enum DigitalSmallLayout: String, CaseIterable, Sendable {
    /// Two giant stacked rows (`HH` over `MM`) filling the square tile for maximum CarPlay glanceability.
    case stacked
    /// Single-row `HH:MM` with pearl colon orbs matching the wide Medium and iOS app hero clock.
    case horizontal
}

/// Pure geometry for the combined `HH:MM` digital clock face used by:
/// - `DigitalTimeWidget` (`.systemSmall` stacked or horizontal, and `.systemMedium` wide horizontal)
/// - The iOS app's live full-screen `HH:MM` hero clock
///
/// Shares the exact SF Pro Rounded Heavy calibration, per-slot tilts/nudges, overlap tracking, and
/// pearl colon metrics of `MenuHeroClock` and `DigitalWidgetLayout`.
struct DigitalTimeLayout {
    struct PlacedDigit {
        let digit: Character
        /// Left edge of the digit's ink in virtual design coordinates.
        let x: CGFloat
        /// Baseline y in virtual design coordinates (y increases downward).
        let baseline: CGFloat
        let width: CGFloat
        let slot: Int
        let tilt: CGFloat
        let offset: CGPoint
        let isAlternate: Bool
        /// Index of the preceding digit in the same row whose overlap join clips onto this digit.
        let joinPartnerIndex: Int?
    }

    let designSize: CGSize
    let digits: [PlacedDigit]
    let orbCentres: [CGPoint]
    let orbRadius: CGFloat

    /// Wide horizontal `HH:MM` layout (used by `.systemMedium`, `.systemSmall` horizontal mode,
    /// and the iOS app).
    ///
    /// Sized to a `656 × 288` virtual canvas (~2.28:1) so even the widest 4-digit 24-hour times
    /// (`08:08`, `20:58`) stay cleanly inside rounded widget corners with balanced breathing room.
    static func makeHorizontal(hour: String, minute: String,
                               width: (Character) -> CGFloat) -> DigitalTimeLayout {
        let canvas = CGSize(width: 656, height: 288)
        let baseline: CGFloat = 250
        let hero = HeroLayout.make(
            hour: hour,
            minute: minute,
            tracking: HeroMetrics.tracking,
            colonGap: HeroMetrics.colonGap,
            width: width
        )
        let left = (canvas.width - hero.inkWidth) / 2

        let hourCount = Array(hour).filter { $0.isNumber }.count
        var placed: [PlacedDigit] = []
        for item in hero.items {
            // Keep slot tilts aligned to hour slots (0–1) and minute slots (2–3) even for 1-digit hours.
            let slot: Int
            if item.index < hourCount {
                slot = hourCount == 1 ? 1 : min(item.index, 1)
            } else {
                slot = min(2 + (item.index - hourCount), 3)
            }
            let partner: Int? = item.isGroupStart ? nil : (item.index - 1)
            placed.append(PlacedDigit(
                digit: item.digit,
                x: left + item.x,
                baseline: baseline,
                width: item.width,
                slot: slot,
                tilt: DigitalWidgetLayout.positionTilts[slot],
                offset: DigitalWidgetLayout.positionOffsets[slot],
                isAlternate: item.index % 2 == 1,
                joinPartnerIndex: partner
            ))
        }

        // Colon pearls calibrated to `MenuHeroClock`'s exact visual positions relative to `orbX`.
        let topOriginY: CGFloat = baseline - 242
        let orbCentres: [CGPoint] = [
            CGPoint(x: left + hero.orbX - 3.0926, y: topOriginY + 86 - 0.5279),
            CGPoint(x: left + hero.orbX - 10 + 12.5272, y: topOriginY + 181 + 4.9519),
        ]

        return DigitalTimeLayout(
            designSize: canvas,
            digits: placed,
            orbCentres: orbCentres,
            orbRadius: DigitalWidgetLayout.orbRadius
        )
    }

    /// Square stacked `HH` over `MM` layout for `.systemSmall` (designed for 1-stack CarPlay
    /// dashboards and compact Home Screen tiles where maximum numeral height wins at 65 mph).
    ///
    /// Uses a `492 × 492` virtual square: two full-height rows stacked with a clean breath
    /// between hour and minute and zero colon clutter (hour on top, minute below).
    static func makeStacked(hour: String, minute: String,
                            width: (Character) -> CGFloat) -> DigitalTimeLayout {
        let side: CGFloat = 492
        let canvas = CGSize(width: side, height: side)
        let rowSpacing: CGFloat = 230
        // Cap height at fontScale 0.96 is ~207.4 ref px; two rows separated by 230 ref px leave
        // crisp visual breathing room even on worst-case tilted pairs (e.g. 20:30) and ~27 ref px
        // top/bottom inner margin inside the 492 square.
        let capHeight: CGFloat = HeroMetrics.capHeight * DigitalWidgetLayout.fontScale
        let totalHeight = capHeight + rowSpacing
        let topEdge = (side - totalHeight) / 2
        let hourBaseline = topEdge + capHeight
        let minuteBaseline = hourBaseline + rowSpacing

        let hourChars = Array(hour).filter { $0.isNumber }
        let minuteChars = Array(minute).filter { $0.isNumber }

        var placed: [PlacedDigit] = []

        func placeRow(_ chars: [Character], baseline: CGFloat, slotBase: Int, alternateParity: Int) {
            var raw: [(digit: Character, x: CGFloat, width: CGFloat)] = []
            var cursor: CGFloat = 0
            for digit in chars {
                let w = width(digit)
                raw.append((digit, cursor, w))
                cursor += HeroMetrics.advance(digit) + HeroMetrics.tracking
            }
            let rowWidth = raw.last.map { $0.x + $0.width } ?? 0
            let originX = (side - rowWidth) / 2
            let startIndex = placed.count

            for (i, item) in raw.enumerated() {
                let slot = min(slotBase + (chars.count == 1 ? 1 : i), 3)
                placed.append(PlacedDigit(
                    digit: item.digit,
                    x: originX + item.x,
                    baseline: baseline,
                    width: item.width,
                    slot: slot,
                    tilt: DigitalWidgetLayout.positionTilts[slot],
                    offset: DigitalWidgetLayout.positionOffsets[slot],
                    isAlternate: (i + alternateParity) % 2 == 1,
                    joinPartnerIndex: i > 0 ? (startIndex + i - 1) : nil
                ))
            }
        }

        // Hour row starts primary→alternate; minute row mirrors alternate→primary for diagonal balance.
        placeRow(hourChars, baseline: hourBaseline, slotBase: 0, alternateParity: 0)
        placeRow(minuteChars, baseline: minuteBaseline, slotBase: 2, alternateParity: 1)

        return DigitalTimeLayout(
            designSize: canvas,
            digits: placed,
            orbCentres: [],
            orbRadius: DigitalWidgetLayout.orbRadius
        )
    }
}
