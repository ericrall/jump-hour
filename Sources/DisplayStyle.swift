import CoreGraphics
import Foundation

/// A per-display icon style. Every field is optional: `nil` inherits the global preference, so a
/// display only stores what the user actually changed for it.
struct DisplayStyle: Codable, Equatable {
    var side: CGFloat?
    var filled: Bool?

    var isEmpty: Bool {
        side == nil && filled == nil
    }

    /// Merge over the global preferences.
    func resolved(side defaultSide: CGFloat,
                  filled defaultFilled: Bool) -> (side: CGFloat, filled: Bool) {
        (side ?? defaultSide,
         filled ?? defaultFilled)
    }
}

/// Where the per-display styles live and how they are keyed.
enum DisplayStyleStore {
    static let key = "displayStyles"

    static func encode(_ styles: [String: DisplayStyle]) -> Data? {
        try? JSONEncoder().encode(styles)
    }

    static func decode(_ data: Data?) -> [String: DisplayStyle] {
        guard let data, let styles = try? JSONDecoder().decode([String: DisplayStyle].self, from: data) else {
            return [:]
        }
        return styles
    }
}
