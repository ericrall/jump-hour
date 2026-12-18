import CoreGraphics

/// How big the menu-bar icon may be.
///
/// The status item's own display draws the item's view whole, but macOS clones the item onto the
/// other displays and clips each clone to the item's tile (the status-bar thickness, 22 pt). So a
/// larger icon that overshoots the tile is drawn in full on the display that owns the item's window
/// and flattened on every other display. The size is therefore capped by the smallest tile: with a
/// second display attached the larger icon is the standard tile, and only a single display can use
/// the overshoot. The numerals derive from this side (`DialGeometry`), so they scale with it.
enum IconSizing {
    /// The tile: what every display can show.
    static let standard: CGFloat = 22
    /// The largest icon on a display that can draw past its tile.
    static let largest: CGFloat = 24
    /// How far `largest` overshoots the tile.
    static var overshoot: CGFloat { largest - standard }

    /// - Parameters:
    ///   - ownTile: the status-bar thickness on the display that owns the item's window.
    ///   - replicaTiles: the tiles of the displays that only draw a clipped clone.
    static func largeSide(ownTile: CGFloat, replicaTiles: [CGFloat]) -> CGFloat {
        var allowed = ownTile + overshoot
        for tile in replicaTiles where tile > 0 {
            allowed = min(allowed, tile)
        }
        return min(largest, max(standard, allowed.rounded(.down)))
    }
}
