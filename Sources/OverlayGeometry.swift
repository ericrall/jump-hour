import CoreGraphics

/// One overlay window's placement: which screen, how tall its bar is, how big the icon is, and
/// where the window goes. The window spans the menu bar so the icon can be centred in it.
struct OverlayPlacement: Equatable {
    let screen: CGRect
    let barHeight: CGFloat
    let iconSide: CGFloat
    let frame: CGRect
}

/// The status item's own display can draw the whole view, but every other display only gets a copy
/// clipped to the item's tile — and one item cannot render two different pictures. The overlays are
/// our own windows on each display, so each can show its own size and style.
enum OverlayGeometry {
    static let minSide: CGFloat = 22
    static let maxSide: CGFloat = 30
    static let barInset: CGFloat = 4

    /// One display's window. The status item reserves `itemLength`; an icon wider than that grows
    /// the window to the left, so it never reaches past the item's right edge into the bar's margin.
    static func placement(screen: CGRect,
                          barHeight: CGFloat,
                          side: CGFloat,
                          itemRightGap: CGFloat,
                          itemLength: CGFloat,
                          minSide: CGFloat = OverlayGeometry.minSide,
                          maxSide: CGFloat = OverlayGeometry.maxSide,
                          barInset: CGFloat = OverlayGeometry.barInset) -> OverlayPlacement? {
        guard screen.width > 0, screen.height > 0, barHeight > 0 else { return nil }
        let icon = min(maxSide, max(minSide, side))
        let width = max(itemLength, icon + 4)
        let x = screen.maxX - itemRightGap - width
        return OverlayPlacement(screen: screen,
                                barHeight: barHeight,
                                iconSide: icon,
                                frame: CGRect(x: x, y: screen.maxY - barHeight,
                                              width: width, height: barHeight))
    }

    /// Every display's window, sizing each icon from that display's bar.
    static func placements(screens: [CGRect],
                           barHeights: [CGFloat],
                           itemRightGap: CGFloat,
                           itemLength: CGFloat,
                           minSide: CGFloat = OverlayGeometry.minSide,
                           maxSide: CGFloat = OverlayGeometry.maxSide,
                           barInset: CGFloat = OverlayGeometry.barInset) -> [OverlayPlacement] {
        screens.enumerated().compactMap { index, screen in
            guard index < barHeights.count else { return nil }
            let bar = barHeights[index]
            return placement(screen: screen, barHeight: bar,
                             side: bar - barInset,
                             itemRightGap: itemRightGap, itemLength: itemLength,
                             minSide: minSide, maxSide: maxSide, barInset: barInset)
        }
    }
}
