import CoreGraphics

/// The hero's type metrics: SF Pro Rounded's advances at the reference's cap height, and the
/// tracking and colon gap measured from the reference. These are numbers, not outlines — the
/// glyphs themselves come from the system font at draw time.
enum HeroMetrics {
    static let capHeight: CGFloat = 216

    static let advances: [Character: CGFloat] = [
        "0": 208.9, "1": 153.1, "2": 190.9, "3": 198.1, "4": 202.4,
        "5": 199.2, "6": 204.5, "7": 181.2, "8": 208.9, "9": 204.5,
    ]

    static let tracking: CGFloat = -70.1
    static let colonGap: CGFloat = 47.2

    static func advance(_ digit: Character) -> CGFloat {
        advances[digit] ?? 200
    }
}
