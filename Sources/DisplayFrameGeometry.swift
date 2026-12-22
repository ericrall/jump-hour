import CoreGraphics

/// Pure geometry for the display-frame overlay that masks the 20 pt window margins and rounded
/// corner spandrels as a seamless continuation of the menu bar.
///
/// All frames are in AppKit screen coordinates (origin at bottom-left of the primary display,
/// y increasing upward), matching `NSScreen.frame` and `NSScreen.visibleFrame`.
///
/// Pure geometry, no AppKit: `tests/display-frame` exercises it exhaustively.
struct DisplayFrameGeometry: Equatable {
    /// Continuous corner radius matching standard macOS 27 windows (`NSThemeFrame.cornerRadius`).
    static let defaultCornerRadius: CGFloat = 16

    /// Full screen frame in Cocoa coordinates.
    let screenFrame: CGRect

    /// Overlay window frame in Cocoa coordinates: sits strictly below the menu bar so it never
    /// overlaps status items or interferes with `MenuBarAgent`'s backdrop sampling.
    let windowFrame: CGRect

    /// The inner transparent aperture in window-local coordinates (origin at `windowFrame.origin`),
    /// matching `WindowMarginPlan.safeFrame` 1:1.
    let cutoutRect: CGRect

    /// Clamped continuous corner radius for `cutoutRect`.
    let cornerRadius: CGFloat

    /// Measured menu-bar thickness at the top of the display (`0` when auto-hidden).
    let barHeight: CGFloat

    /// Computes the display frame geometry for one screen, or `nil` if margins are disabled
    /// (`.none`) or the display is too small to leave a valid `WindowMarginPlan.safeFrame`.
    init?(screenFrame: CGRect,
          visibleFrame: CGRect,
          horizontalMargin: CGFloat = WindowMarginPlan.targetMargin,
          bottomMargin: CGFloat = WindowMarginPlan.targetMargin,
          cornerRadius: CGFloat = DisplayFrameGeometry.defaultCornerRadius) {
        let hMargin = max(0, horizontalMargin)
        let bMargin = max(0, bottomMargin)
        guard hMargin > 0 || bMargin > 0 else { return nil }

        let barHeight = max(0, screenFrame.maxY - visibleFrame.maxY)
        let windowHeight = screenFrame.height - barHeight
        guard screenFrame.width > 0, windowHeight > 0 else { return nil }

        let safeWidth = visibleFrame.width - 2 * hMargin
        let safeHeight = visibleFrame.height - bMargin
        guard safeWidth >= WindowMarginPlan.minimumSide,
              safeHeight >= WindowMarginPlan.minimumSide else { return nil }

        let windowFrame = CGRect(
            x: screenFrame.minX,
            y: screenFrame.minY,
            width: screenFrame.width,
            height: windowHeight
        )

        // Safe rect in Cocoa screen coords: `hMargin` inset on left and right, `bMargin` on bottom
        // of `visibleFrame`, top flush with `visibleFrame.maxY` (bottom of the menu bar).
        let safeCocoa = CGRect(
            x: visibleFrame.minX + hMargin,
            y: visibleFrame.minY + bMargin,
            width: safeWidth,
            height: safeHeight
        )

        let cutout = CGRect(
            x: safeCocoa.minX - windowFrame.minX,
            y: safeCocoa.minY - windowFrame.minY,
            width: safeCocoa.width,
            height: safeCocoa.height
        )

        let maxRadius = min(cutout.width / 4, cutout.height / 4)
        self.screenFrame = screenFrame
        self.windowFrame = windowFrame
        self.cutoutRect = cutout
        self.cornerRadius = max(0, min(cornerRadius, maxRadius))
        self.barHeight = barHeight
    }

    init?(screenFrame: CGRect,
          visibleFrame: CGRect,
          margin: CGFloat,
          cornerRadius: CGFloat = DisplayFrameGeometry.defaultCornerRadius) {
        self.init(screenFrame: screenFrame,
                  visibleFrame: visibleFrame,
                  horizontalMargin: margin,
                  bottomMargin: margin,
                  cornerRadius: cornerRadius)
    }

    init?(screenFrame: CGRect,
          visibleFrame: CGRect,
          policy: DisplayMarginPolicy,
          cornerRadius: CGFloat = DisplayFrameGeometry.defaultCornerRadius) {
        self.init(screenFrame: screenFrame,
                  visibleFrame: visibleFrame,
                  horizontalMargin: policy.horizontalMargin,
                  bottomMargin: policy.bottomMargin,
                  cornerRadius: cornerRadius)
    }

    /// Position of the full desktop wallpaper inside `windowFrame`-local coordinates so image
    /// wallpapers align 1:1 with the pixels behind the menu bar above.
    var wallpaperRectInWindow: CGRect {
        CGRect(
            x: screenFrame.minX - windowFrame.minX,
            y: screenFrame.minY - windowFrame.minY,
            width: screenFrame.width,
            height: screenFrame.height
        )
    }

    /// Aspect-fill / aspect-fit / stretch / center destination rect for an image wallpaper of
    /// `imageSize` mapped onto `screenFrame` (returned in window-local coordinates).
    func imageDrawRect(imageSize: CGSize, placement: WallpaperPlacement) -> CGRect {
        let canvas = wallpaperRectInWindow
        guard imageSize.width > 0, imageSize.height > 0 else { return canvas }
        switch placement {
        case .stretch:
            return canvas
        case .crop:
            let scale = max(canvas.width / imageSize.width, canvas.height / imageSize.height)
            let w = imageSize.width * scale
            let h = imageSize.height * scale
            return CGRect(x: canvas.midX - w / 2, y: canvas.midY - h / 2, width: w, height: h)
        case .fit:
            let scale = min(canvas.width / imageSize.width, canvas.height / imageSize.height)
            let w = imageSize.width * scale
            let h = imageSize.height * scale
            return CGRect(x: canvas.midX - w / 2, y: canvas.midY - h / 2, width: w, height: h)
        case .center:
            return CGRect(x: canvas.midX - imageSize.width / 2,
                          y: canvas.midY - imageSize.height / 2,
                          width: imageSize.width,
                          height: imageSize.height)
        }
    }

    /// Whether a layer-0 window covering `windowBoundsAX` fills the entire display (e.g. borderless
    /// fullscreen video or game), in which case the frame overlay should hide on that display.
    static func coversFullDisplay(windowBoundsAX: CGRect,
                                  screenFrameAX: CGRect,
                                  tolerance: CGFloat = 2) -> Bool {
        windowBoundsAX.minX <= screenFrameAX.minX + tolerance
            && windowBoundsAX.minY <= screenFrameAX.minY + tolerance
            && windowBoundsAX.maxX >= screenFrameAX.maxX - tolerance
            && windowBoundsAX.maxY >= screenFrameAX.maxY - tolerance
    }

    /// Convert a Cocoa `NSScreen.frame` into Accessibility / CoreGraphics coordinates (top-left of
    /// the primary display, y increasing downward).
    static func screenFrameAX(cocoaFrame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: cocoaFrame.minX,
               y: primaryHeight - cocoaFrame.maxY,
               width: cocoaFrame.width,
               height: cocoaFrame.height)
    }

    /// Normalizes a system wallpaper colour key (`"gold2"`, `"roseGold"`, `"Gold 2"`) so it matches
    /// `/System/Library/Desktop Pictures/Solid Colors/*.png` basenames without hardcoded RGB tables.
    static func normalizedColorKey(_ raw: String) -> String {
        String(raw.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}

/// How macOS places an image wallpaper on a display (`EncodedOptionValues.values.placement`).
enum WallpaperPlacement: String, Equatable {
    case crop
    case fit
    case stretch
    case center

    init(storeID: String?) {
        switch storeID?.lowercased() {
        case "fit": self = .fit
        case "stretch", "fill": self = .stretch
        case "center": self = .center
        default: self = .crop
        }
    }
}
