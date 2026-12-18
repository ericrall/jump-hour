import CoreGraphics

/// Where each digit sits in the hero, and where the colon's pearls go. Pure geometry: the
/// metrics come from the traced glyph data, so this is testable without rendering.
struct HeroLayout {
    struct Item {
        let digit: Character
        /// Left edge of the digit's ink, in reference pixels from the start of the string.
        let x: CGFloat
        let width: CGFloat
        let index: Int
        /// The first digit of its hour or minute group.
        let isGroupStart: Bool
    }

    let items: [Item]
    /// Right edge of the last digit's ink, in the same coordinates.
    let inkWidth: CGFloat
    /// Centre of the visual gap between the hour and the minute groups.
    let orbX: CGFloat

    static func make(hour: String, minute: String,
                     tracking: CGFloat = HeroMetrics.tracking,
                     colonGap: CGFloat = HeroMetrics.colonGap,
                     width: (Character) -> CGFloat) -> HeroLayout {
        let hourDigits = Array(hour).filter { $0.isNumber }
        let minuteDigits = Array(minute).filter { $0.isNumber }
        var items: [Item] = []
        var x: CGFloat = 0
        var index = 0
        for (group, digits) in [hourDigits, minuteDigits].enumerated() {
            if group == 1 { x += colonGap }
            for (positionInGroup, digit) in digits.enumerated() {
                let digitWidth = width(digit)
                items.append(Item(digit: digit, x: x, width: digitWidth, index: index,
                                  isGroupStart: positionInGroup == 0))
                x += HeroMetrics.advance(digit) + tracking
                index += 1
            }
        }
        let inkWidth = items.last.map { $0.x + $0.width } ?? 0
        var orbX = inkWidth / 2
        if let lastHour = items.first(where: { $0.index == hourDigits.count - 1 }),
           let firstMinute = items.first(where: { $0.index == hourDigits.count }) {
            orbX = (lastHour.x + lastHour.width + firstMinute.x) / 2
        }
        return HeroLayout(items: items, inkWidth: inkWidth, orbX: orbX)
    }
}
