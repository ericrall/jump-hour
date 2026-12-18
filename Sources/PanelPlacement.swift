import CoreGraphics

/// Where the menu panel sits relative to the status item. Pure geometry so the edge cases —
/// a display's menu bar, both sides of the screen, an oversized panel — are unit-testable.
enum PanelPlacement {
    /// The gap between the menu bar and the panel's top edge.
    static let gap: CGFloat = 6
    /// The panel never touches a screen edge.
    static let margin: CGFloat = 8

    /// `itemFrame` and the screen rectangles are in the same coordinate space (AppKit screen
    /// coordinates: origin bottom-left, the menu bar at the top of the screen).
    static func frame(itemFrame: CGRect, screenFrame: CGRect, visibleFrame: CGRect,
                      size: CGSize) -> CGRect {
        let width = min(size.width, visibleFrame.width - margin * 2)
        let height = min(size.height, visibleFrame.height - margin * 2)

        // Right-align with the item's trailing edge, then keep it on the screen.
        var x = itemFrame.maxX - width
        x = min(max(x, visibleFrame.minX + margin), visibleFrame.maxX - width - margin)

        // Below the item. The top edge may reach the bottom of the menu bar (the top of the
        // visible frame); the sides and the bottom keep their margin.
        var y = itemFrame.minY - gap - height
        y = min(y, visibleFrame.maxY - height)
        y = max(y, visibleFrame.minY + margin)

        return CGRect(x: x, y: y, width: width, height: height)
    }
}
