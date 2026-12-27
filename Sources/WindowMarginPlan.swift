import CoreGraphics

/// Per-display margin and display-frame policy.
///
/// Physical displays keep the full 20 pt left, right, and bottom margins (`.full`).
/// Apple's High-Performance Screen Sharing Virtual Display adapts automatically to the remote
/// device's orientation:
/// - **Portrait** (`height > width`, e.g. iOS portrait): turns off the left and right side margins
///   and frame bars (`.bottomOnly`: 0 pt sides, 20 pt bottom) so tight screens keep full width.
/// - **Landscape** (`width >= height`, e.g. rotated iOS landscape): turns off the frame and window
///   margins completely (`.none`).
enum DisplayMarginPolicy: Equatable {
    case full
    case bottomOnly
    case none

    var horizontalMargin: CGFloat {
        switch self {
        case .full: return WindowMarginPlan.targetMargin
        case .bottomOnly, .none: return 0
        }
    }

    var bottomMargin: CGFloat {
        switch self {
        case .full, .bottomOnly: return WindowMarginPlan.targetMargin
        case .none: return 0
        }
    }

    var isEnabled: Bool { self != .none }

    /// CoreGraphics display signature of macOS High-Performance Screen Sharing's virtual display:
    /// vendor `0x6161706c` (`"aapl"`), model `0x1234`, serial `0x6d767300..0x6d7673ff` (`"mvs\0"`).
    static let screenSharingVirtualVendor: UInt32 = 0x6161_706c
    static let screenSharingVirtualModel: UInt32 = 0x1234
    static let screenSharingVirtualSerialPrefix: UInt32 = 0x6d76_7300
    static let screenSharingVirtualSerialMask: UInt32 = 0xFFFF_FF00

    /// True when the display metadata identifies a High-Performance Screen Sharing Virtual Display.
    static func isScreenSharingVirtualDisplay(localizedName: String,
                                              vendorNumber: UInt32,
                                              modelNumber: UInt32,
                                              serialNumber: UInt32,
                                              isBuiltin: Bool) -> Bool {
        guard !isBuiltin else { return false }
        let matchesAppleMVD = vendorNumber == screenSharingVirtualVendor
            && modelNumber == screenSharingVirtualModel
            && (serialNumber & screenSharingVirtualSerialMask) == screenSharingVirtualSerialPrefix
        if matchesAppleMVD { return true }
        let lower = localizedName.lowercased()
        return lower.contains("screen sharing") && lower.contains("virtual")
    }

    /// Resolves the display's margin & frame policy from its dimensions and virtual-display status.
    static func resolve(screenSize: CGSize, isScreenSharingVirtual: Bool) -> DisplayMarginPolicy {
        guard isScreenSharingVirtual else { return .full }
        return screenSize.height > screenSize.width ? .bottomOnly : .none
    }
}

/// Pure geometry for enforcing 20 pt left, right, and bottom window margins (with the top edge
/// flush against the menu bar) on every standard window on a display.
///
/// Leaving 20 pt on the left, right, and bottom clears macOS 27's Fill-state menu-bar dim (measured
/// clearing threshold: 8 pt left / 9 pt right) and keeps every window — filled, left/right tiled,
/// quarter-tiled, or dragged near an edge — cleanly inside the margin frame.
///
/// Pure geometry, no AppKit: `tests/window-margin` exercises it exhaustively.
struct WindowMarginPlan {
    /// The margin enforced on the left, right, and bottom edges. The top edge stays flush with the
    /// visible frame (bottom of the menu bar).
    static let targetMargin: CGFloat = 20

    /// Windows smaller than this on either axis (small floating palettes, popups, inspectors) are
    /// left untouched.
    static let minimumSide: CGFloat = 200

    /// A window already within this many points of the safe frame counts as satisfied, avoiding
    /// fractional-pixel or Retina rounding jitter.
    static let satisfactionTolerance: CGFloat = 1

    /// Small overhang past the visible frame that macOS's Fill/Tile frames can exhibit.
    static let overshootAllowance: CGFloat = 4

    /// Gap within which an edge is considered snapped/tiled to a screen border (catches 0 pt flush
    /// tiles, macOS's 8 pt "Tiled windows have margins", and near-edge snaps up to 12 pt).
    static let tileSnapBand: CGFloat = 12

    /// The screen's visible frame in Accessibility coordinates: origin at the top-left of the
    /// primary display, y increasing downward.
    let visibleFrame: CGRect

    /// Left and right margin enforced on this display (`0` when sides are disabled).
    let horizontalMargin: CGFloat

    /// Bottom margin enforced on this display (`0` when disabled).
    let bottomMargin: CGFloat

    init(visibleFrame: CGRect,
         horizontalMargin: CGFloat = WindowMarginPlan.targetMargin,
         bottomMargin: CGFloat = WindowMarginPlan.targetMargin) {
        self.visibleFrame = visibleFrame
        self.horizontalMargin = max(0, horizontalMargin)
        self.bottomMargin = max(0, bottomMargin)
    }

    init(visibleFrame: CGRect, policy: DisplayMarginPolicy) {
        self.init(visibleFrame: visibleFrame,
                  horizontalMargin: policy.horizontalMargin,
                  bottomMargin: policy.bottomMargin)
    }

    /// The safe area inside which every managed window must sit: `horizontalMargin` inset on left
    /// and right, `bottomMargin` on bottom, top flush with `visibleFrame.minY`. Nil if disabled or
    /// the display is too small.
    var safeFrame: CGRect? {
        guard horizontalMargin > 0 || bottomMargin > 0 else { return nil }
        let width = visibleFrame.width - 2 * horizontalMargin
        let height = visibleFrame.height - bottomMargin
        guard width >= Self.minimumSide, height >= Self.minimumSide else { return nil }
        return CGRect(
            x: visibleFrame.minX + horizontalMargin,
            y: visibleFrame.minY,
            width: width,
            height: height
        )
    }

    /// Alias for the full safe frame (the target for a filled window).
    var targetFrame: CGRect? { safeFrame }

    /// Whether `window` is already inside the safe margins within `tolerance`.
    func isWithinSafeFrame(_ window: CGRect,
                           tolerance: CGFloat = Self.satisfactionTolerance) -> Bool {
        guard let safe = safeFrame else { return true }
        return window.minX >= safe.minX - tolerance
            && window.maxX <= safe.maxX + tolerance
            && window.minY >= safe.minY - tolerance
            && window.maxY <= safe.maxY + tolerance
    }

    /// Whether `window` is eligible and currently violates any margin on this display.
    func shouldAdjust(_ window: CGRect) -> Bool {
        adjustedFrame(for: window) != nil
    }

    /// Computes the adjusted frame for `window`, or `nil` if `window` is too small or already
    /// respects all margins.
    ///
    /// - **Full-width / Fill / oversized** windows clamp to `safeFrame`.
    /// - **Edge-tiled windows** (left/right halves, quarters, or edge-snapped tall windows) trim
    ///   only the violating outer edge(s) so their inner split seam stays fixed and side-by-side
    ///   tiles never overlap.
    /// - **Floating windows** dragged past a margin nudge back inside first, preserving their size
    ///   whenever they fit inside `safeFrame`.
    func adjustedFrame(for window: CGRect, canResize: Bool = true) -> CGRect? {
        guard let safe = safeFrame,
              window.width >= Self.minimumSide,
              window.height >= Self.minimumSide else { return nil }
        guard !isWithinSafeFrame(window) else { return nil }

        if !canResize {
            let x = min(max(window.minX, safe.minX), max(safe.minX, safe.maxX - window.width))
            let y = min(max(window.minY, safe.minY), max(safe.minY, safe.maxY - window.height))
            return CGRect(x: x.rounded(), y: y.rounded(),
                          width: window.width.rounded(), height: window.height.rounded())
        }

        let tol = Self.satisfactionTolerance
        let violatesLeft = window.minX < safe.minX - tol
        let violatesRight = window.maxX > safe.maxX + tol
        let violatesTop = window.minY < safe.minY - tol
        let violatesBottom = window.maxY > safe.maxY + tol

        let nearTop = window.minY >= visibleFrame.minY - Self.overshootAllowance
            && window.minY <= visibleFrame.minY + Self.tileSnapBand
        let nearBottom = bottomMargin > 0
            && window.maxY >= visibleFrame.maxY - bottomMargin
            && window.maxY <= visibleFrame.maxY + Self.overshootAllowance
        let nearLeftEdge = horizontalMargin > 0
            && window.minX >= visibleFrame.minX - Self.overshootAllowance
            && window.minX < safe.minX - tol
        let nearRightEdge = horizontalMargin > 0
            && window.maxX <= visibleFrame.maxX + Self.overshootAllowance
            && window.maxX > safe.maxX + tol
        let nearBottomEdge = bottomMargin > 0
            && window.maxY <= visibleFrame.maxY + Self.overshootAllowance
            && window.maxY > safe.maxY + tol

        // --- Horizontal ---
        let x: CGFloat
        let width: CGFloat
        if (violatesLeft && violatesRight) || window.width >= safe.width - tol {
            x = safe.minX
            width = safe.width
        } else if violatesLeft {
            let trimmedWidth = window.maxX - safe.minX
            let shouldTrim = nearLeftEdge && (nearTop || nearBottom) && trimmedWidth >= Self.minimumSide
            if shouldTrim {
                x = safe.minX
                width = trimmedWidth
            } else {
                // Floating or dragged off-screen: nudge right, keeping size.
                x = safe.minX
                width = min(window.width, safe.width)
            }
        } else if violatesRight {
            let trimmedWidth = safe.maxX - window.minX
            let shouldTrim = nearRightEdge && (nearTop || nearBottom) && trimmedWidth >= Self.minimumSide
            if shouldTrim {
                x = window.minX
                width = trimmedWidth
            } else {
                // Floating or dragged off-screen: nudge left, keeping size.
                width = min(window.width, safe.width)
                x = max(safe.minX, safe.maxX - width)
            }
        } else {
            x = window.minX
            width = window.width
        }

        // --- Vertical ---
        let y: CGFloat
        let height: CGFloat
        if (violatesTop && violatesBottom) || window.height >= safe.height - tol {
            y = safe.minY
            height = safe.height
        } else if violatesBottom {
            let trimmedHeight = safe.maxY - window.minY
            // Bottom-quarter / bottom-snapped tiled window (snapped horizontally to left or right
            // and vertically to the bottom edge): trim the bottom edge so it does not climb into
            // a top-quarter window above it.
            let isQuarterOrSideAnchored = (nearLeftEdge || nearRightEdge
                                           || abs(window.minX - safe.minX) <= Self.tileSnapBand
                                           || abs(window.maxX - safe.maxX) <= Self.tileSnapBand)
            let shouldTrimBottom = nearBottomEdge
                && !nearTop
                && isQuarterOrSideAnchored
                && trimmedHeight >= Self.minimumSide
            if shouldTrimBottom {
                y = window.minY
                height = trimmedHeight
            } else if nearTop && window.minY <= safe.minY + tol {
                // Already flush against the menu bar: cannot nudge up, must trim bottom.
                y = safe.minY
                height = min(window.height, safe.height)
            } else {
                // Nudge up so the bottom sits at safe.maxY without shrinking unnecessarily.
                height = min(window.height, safe.height)
                y = max(safe.minY, safe.maxY - height)
            }
        } else if violatesTop {
            y = safe.minY
            height = min(window.height, safe.height)
        } else {
            y = window.minY
            height = window.height
        }

        let target = CGRect(x: x.rounded(), y: y.rounded(),
                            width: width.rounded(), height: height.rounded())
        // Re-check after rounding so a 0.5 pt rounding step never crosses back out of safeFrame.
        let clampedX = min(max(target.minX, safe.minX), safe.maxX - min(target.width, safe.width))
        let clampedY = min(max(target.minY, safe.minY), safe.maxY - min(target.height, safe.height))
        let clampedW = min(target.width, safe.maxX - clampedX)
        let clampedH = min(target.height, safe.maxY - clampedY)
        return CGRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
    }

    /// Whether `window` spans the full vertical extent of `visibleFrame` (top-to-bottom),
    /// indicating a system Fill or vertical tile whose height macOS may pin even after horizontal
    /// edges are inset inside `safeFrame`.
    func mayBeSystemPinned(_ window: CGRect) -> Bool {
        guard bottomMargin > 0 else { return false }
        let nearTop = abs(window.minY - visibleFrame.minY) <= Self.tileSnapBand
        let nearBottom = abs(window.maxY - visibleFrame.maxY) <= Self.tileSnapBand
        return nearTop && nearBottom
    }

    /// Whether `actual` sits inside `safeFrame` and closely matches `target` in both origin and
    /// size. Used after Pass 2 unpinning (`Return to Previous Size` / `Zoom` / `Center`) so a
    /// window that collapsed to a smaller centered frame is not mistaken for a satisfied Fill/Tile
    /// target.
    func matchesTarget(_ actual: CGRect,
                       target: CGRect,
                       originTolerance: CGFloat = 12,
                       sizeTolerance: CGFloat = 24) -> Bool {
        guard isWithinSafeFrame(actual, tolerance: 2) else { return false }
        return abs(actual.minX - target.minX) <= originTolerance
            && abs(actual.minY - target.minY) <= originTolerance
            && abs(actual.width - target.width) <= sizeTolerance
            && abs(actual.height - target.height) <= sizeTolerance
    }

    /// Convert a Cocoa visible frame (origin bottom-left of the primary display) into the
    /// Accessibility/CoreGraphics display space (origin top-left of the primary display).
    static func visibleFrameAX(cocoaFrame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: cocoaFrame.minX,
               y: primaryHeight - cocoaFrame.maxY,
               width: cocoaFrame.width,
               height: cocoaFrame.height)
    }

    /// The screen whose visible frame has the largest intersection with the window. A window
    /// spanning displays belongs to the display it mostly covers. If a window was pushed completely
    /// outside visible frames (e.g. slightly above the menu bar), falls back to nearest frame.
    static func screen(containing window: CGRect, screens: [CGRect]) -> CGRect? {
        var best: (frame: CGRect, area: CGFloat)?
        for screen in screens {
            let intersection = window.intersection(screen)
            guard !intersection.isNull, !intersection.isEmpty else { continue }
            let area = intersection.width * intersection.height
            if area > (best?.area ?? 0) {
                best = (screen, area)
            }
        }
        return best?.frame
    }
}
