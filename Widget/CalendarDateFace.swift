import SwiftUI

/// Renders the calendar date widget in the same visual language as the minutes-in-words dial:
/// bold day-of-month numeral centred in the tile, full weekday static along the top arc at
/// 12 o'clock, and full month name static (reading left-to-right) along the bottom arc at 6 o'clock.
struct CalendarDateWidgetView: View {
    let date: Date
    let appearance: WidgetAppearance
    var numeralDesign: NumeralDesign = .rounded
    /// Overrides the ink when WidgetKit replaces the container background (Clear / Tinted glass).
    var inkOverride: Color? = nil
    var calendar: Calendar = .current
    var locale: Locale = .current

    /// Maximum angular span for each static arc (~130°), keeping generous side separation between
    /// the 12 o'clock weekday arc and the 6 o'clock month arc even for long localized names.
    static let arcMaxSpan: CGFloat = .pi * 0.72
    /// Matches `FrameReach.ringSlot` for `.none` (square widget): 0.40 × side.
    static let arcRadiusFraction: CGFloat = 0.40

    var body: some View {
        let dayText = DialMath.dayNumberText(from: date, calendar: calendar)
        let weekday = DialMath.weekdayWord(from: date, calendar: calendar, locale: locale)
        let month = DialMath.monthWord(from: date, calendar: calendar, locale: locale)

        Canvas { context, size in
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            let ink = inkOverride ?? appearance.ink
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let side = min(size.width, size.height)
            let tokens = DialMetrics.widget
            let twoDigit = dayText.count > 1
            let numeralSize = (twoDigit ? tokens.numeralFontSizeTwoDigit : tokens.numeralFontSize) * side
            let arcRadius = side * Self.arcRadiusFraction

            let resolved = context.resolve(
                Text(dayText)
                    .font(.system(size: numeralSize, weight: .bold, design: numeralDesign.design))
                    .foregroundStyle(ink)
            )
            context.draw(resolved, at: center)

            // Static weekday arc centred at 12 o'clock.
            HourRingWidgetView.drawArcText(
                weekday,
                in: context,
                center: center,
                side: side,
                radius: arcRadius,
                centerAngle: 0,
                maxSpan: Self.arcMaxSpan,
                numeralDesign: numeralDesign,
                ink: ink
            )

            // Static month arc centred at 6 o'clock (automatically flipped to read left-to-right).
            HourRingWidgetView.drawArcText(
                month,
                in: context,
                center: center,
                side: side,
                radius: arcRadius,
                centerAngle: .pi,
                maxSpan: Self.arcMaxSpan,
                numeralDesign: numeralDesign,
                ink: ink
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(weekday), \(month) \(dayText)")
    }
}
