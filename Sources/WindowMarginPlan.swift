import CoreGraphics
import Foundation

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

    /// Gap from a screen edge within which macOS Sequoia/Tahoe's drag-to-edge tiling hotzones can
    /// trigger a multi-frame spring animation after mouse release.
    static let hotzoneBand: CGFloat = 24

    /// Minimum size reduction below `safeFrame` (on at least one axis) required for a frame to
    /// count as a non-filled window eligible to remember and restore on un-fill.
    static let nonFilledMarginDelta: CGFloat = 60

    /// Minimum pointer/window travel distance from `safeFrame.origin` required before a same-size
    /// titlebar drag un-fills the window (ignores small accidental titlebar click jitter).
    static let dragUnfillMinDistance: CGFloat = 32

    /// Maximum width/height delta allowed for a drag to count as a titlebar move (not a corner
    /// resize or macOS edge-tile half-snap).
    static let dragUnfillMaxSizeDelta: CGFloat = 4

    /// Quiet dwell interval at `safeFrame` (and cooldown after a `jump hour` clamp to `safeFrame`)
    /// required before a `safeFrame -> visibleFrame` Fill jump triggers toggle-off un-fill.
    static let fillToggleQuietInterval: TimeInterval = 1.2

    /// Guard window after an un-fill during which a macOS `WindowManager` Fill completion bounce
    /// back to `visibleFrame` (without any intervening mouse click) re-asserts the un-fill target
    /// instead of clamping back to `safeFrame`.
    static let unfillBounceGuardInterval: TimeInterval = 1.0

    /// Fallback un-fill dimensions as fractions of `safeFrame` when a window was already filled on
    /// launch and has no recorded pre-Fill size on the display.
    static let unfillFallbackWidthFraction: CGFloat = 0.72
    static let unfillFallbackHeightFraction: CGFloat = 0.78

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

    /// Whether `window` sits inside `safeFrame` and fills it (matching origin & size within
    /// `matchesTarget` tolerances).
    func isFilledToSafeFrame(_ window: CGRect) -> Bool {
        guard let safe = safeFrame else { return false }
        return matchesTarget(window, target: safe)
    }

    /// Whether `window` spans both the full width and full height of `visibleFrame` within
    /// `tileSnapBand` — catching both 0 pt macOS Fill `(0, 31, 2560x1409)` and 8 pt tiled-margin
    /// Fill `(8, 39, 2544x1393)` while returning `false` for left/right/quarter tiles and windows
    /// already clamped to `safeFrame`.
    func isSystemFillFrame(_ window: CGRect) -> Bool {
        guard safeFrame != nil, !isFilledToSafeFrame(window) else { return false }
        let nearLeft = abs(window.minX - visibleFrame.minX) <= Self.tileSnapBand
        let nearRight = abs(window.maxX - visibleFrame.maxX) <= Self.tileSnapBand
        let nearTop = abs(window.minY - visibleFrame.minY) <= Self.tileSnapBand
        let nearBottom = abs(window.maxY - visibleFrame.maxY) <= Self.tileSnapBand
        return nearLeft && nearRight && nearTop && nearBottom
    }

    /// Whether `window` sits near macOS's left, right, or top edge-tiling hotzone band. Used by
    /// `WindowMarginStateMachine` to wait full spring-settle ticks after edge drops, preventing
    /// mid-animation races with `WindowManager`.
    func isNearHotzoneEdge(_ window: CGRect) -> Bool {
        let nearLeft = window.minX <= visibleFrame.minX + Self.hotzoneBand
        let nearRight = window.maxX >= visibleFrame.maxX - Self.hotzoneBand
        let nearTop = window.minY <= visibleFrame.minY + Self.hotzoneBand
        return nearLeft || nearRight || nearTop
    }

    /// Whether `window` looks like a freshly-tiled macOS `WindowManager` full-height frame
    /// (`leftHalf`, `rightHalf`, or `Fill`): spans the full vertical extent of `visibleFrame`
    /// within `tileSnapBand` and touches the left or right `visibleFrame` edge.
    func isSystemTiledFrame(_ window: CGRect) -> Bool {
        guard safeFrame != nil, !isFilledToSafeFrame(window) else { return false }
        let nearTop = abs(window.minY - visibleFrame.minY) <= Self.tileSnapBand
        let nearBottom = abs(window.maxY - visibleFrame.maxY) <= Self.tileSnapBand
        let nearLeft = abs(window.minX - visibleFrame.minX) <= Self.tileSnapBand
        let nearRight = abs(window.maxX - visibleFrame.maxX) <= Self.tileSnapBand
        return nearTop && nearBottom && (nearLeft || nearRight)
    }

    /// Whether `window` sits inside `safeFrame` and is substantially smaller than `safeFrame`
    /// (`>= 60 pt` smaller on at least one axis), making it eligible to remember as a window's
    /// pre-Fill frame.
    func isNonFilledFrame(_ window: CGRect) -> Bool {
        guard let safe = safeFrame,
              window.width >= Self.minimumSide,
              window.height >= Self.minimumSide,
              isWithinSafeFrame(window, tolerance: 2) else { return false }
        return (safe.width - window.width) >= Self.nonFilledMarginDelta
            || (safe.height - window.height) >= Self.nonFilledMarginDelta
    }

    /// Computes the target frame for un-filling a window out of `safeFrame` (via titlebar drag-away
    /// or Fill toggle-off). Always lies strictly inside `safeFrame` and is guaranteed smaller than
    /// `safeFrame` (falling back to ~72% × 78% of `safeFrame` when `preferred` is absent or too
    /// large for this display).
    func unfillFrame(preferred: CGRect?,
                     anchorOrigin: CGPoint? = nil,
                     cursorX: CGFloat? = nil) -> CGRect? {
        guard let safe = safeFrame else { return nil }

        let fallbackW = min(safe.width,
                            max(Self.minimumSide, (safe.width * Self.unfillFallbackWidthFraction).rounded()))
        let fallbackH = min(safe.height,
                            max(Self.minimumSide, (safe.height * Self.unfillFallbackHeightFraction).rounded()))

        var usedPreferredSize = false
        let width: CGFloat
        let height: CGFloat
        if let preferred,
           preferred.width >= Self.minimumSide,
           preferred.height >= Self.minimumSide {
            let clampedW = min(safe.width, preferred.width.rounded())
            let clampedH = min(safe.height, preferred.height.rounded())
            let hasNonFilledMargin = (safe.width - clampedW) >= Self.nonFilledMarginDelta
                || (safe.height - clampedH) >= Self.nonFilledMarginDelta
            if hasNonFilledMargin {
                width = clampedW
                height = clampedH
                usedPreferredSize = true
            } else {
                width = fallbackW
                height = fallbackH
            }
        } else {
            width = fallbackW
            height = fallbackH
        }

        let rawX: CGFloat
        let rawY: CGFloat
        if let anchor = anchorOrigin {
            rawX = cursorX.map { ($0 - width / 2).rounded() } ?? anchor.x.rounded()
            rawY = anchor.y.rounded()
        } else if usedPreferredSize,
                  let preferred,
                  visibleFrame.contains(CGPoint(x: preferred.midX, y: preferred.midY)) {
            rawX = preferred.minX.rounded()
            rawY = preferred.minY.rounded()
        } else {
            rawX = (safe.minX + (safe.width - width) / 2).rounded()
            rawY = (safe.minY + (safe.height - height) / 2).rounded()
        }

        let x = min(max(rawX, safe.minX), max(safe.minX, safe.maxX - width))
        let y = min(max(rawY, safe.minY), max(safe.minY, safe.maxY - height))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Returns the un-fill target frame when a titlebar drag pulled a filled window out of
    /// `safeFrame` without resizing it, or `nil` when the drag should be handled normally
    /// (small click jitter `< 32 pt`, corner resize, or macOS edge-tile half-snap where size
    /// changed by `> 4 pt`).
    func dragUnfillTarget(dragStart: CGRect,
                          afterDrag: CGRect,
                          preferred: CGRect?,
                          cursorX: CGFloat? = nil) -> CGRect? {
        guard isFilledToSafeFrame(dragStart) else { return nil }
        guard abs(afterDrag.width - dragStart.width) <= Self.dragUnfillMaxSizeDelta,
              abs(afterDrag.height - dragStart.height) <= Self.dragUnfillMaxSizeDelta else {
            return nil
        }
        let dx = afterDrag.minX - dragStart.minX
        let dy = afterDrag.minY - dragStart.minY
        guard hypot(dx, dy) >= Self.dragUnfillMinDistance else { return nil }
        return unfillFrame(preferred: preferred, anchorOrigin: afterDrag.origin, cursorX: cursorX)
    }

    /// Returns the un-fill target frame when a window that had been sitting quietly at `safeFrame`
    /// (`>= 1.2 s`, with no `jump hour` clamp in the last `1.2 s`) jumps to macOS's system Fill
    /// frame (titlebar double-click or `Window > Fill` toggle-off).
    func fillToggleUnfillTarget(current: CGRect,
                                safeSettledFor: TimeInterval,
                                sinceLastClamp: TimeInterval,
                                preferred: CGRect?) -> CGRect? {
        guard isSystemFillFrame(current) else { return nil }
        guard safeSettledFor >= Self.fillToggleQuietInterval,
              sinceLastClamp >= Self.fillToggleQuietInterval else { return nil }
        return unfillFrame(preferred: preferred)
    }

    /// Re-asserts a recent un-fill target when macOS's `WindowManager` Fill completion callback
    /// bounces the window back to `isSystemFillFrame` within `1.0 s` after an un-fill (with no
    /// intervening mouse click). Returns `nil` once the guard window expires so an intentional
    /// subsequent Fill re-fills cleanly to `safeFrame`.
    func unfillBounceReassertTarget(current: CGRect,
                                    recentUnfillTarget: CGRect,
                                    sinceUnfill: TimeInterval) -> CGRect? {
        guard isSystemFillFrame(current),
              sinceUnfill >= 0,
              sinceUnfill <= Self.unfillBounceGuardInterval,
              isNonFilledFrame(recentUnfillTarget) else {
            return nil
        }
        return recentUnfillTarget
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
