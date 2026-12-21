import AppKit
import CoreGraphics
import SwiftUI

/// Pure geometry for rounding the bottom outer corners of a built-in MacBook display so they
/// mirror the physical top corners of the panel bezel.
struct ScreenCornerGeometry: Equatable {
    /// Physical top-corner continuous curve radius of Apple Silicon Liquid Retina XDR MacBooks
    /// (~3.75 mm -> ~17 pt at 1352×878, ~19 pt at native 1512×982 and 1728×1117).
    static let defaultPhysicalRadiusMM: CGFloat = 3.75

    /// Continuous curve extent multiplier: Apple's `.continuous` squircle transitions over
    /// ~1.528× radius from each corner before meeting the straight edge.
    static let continuousExtentMultiplier: CGFloat = 1.6

    let radius: CGFloat
    let cornerExtent: CGFloat
    let bottomLeftWindowFrame: CGRect
    let bottomRightWindowFrame: CGRect

    init?(screenFrame: CGRect,
          physicalWidthMM: CGFloat,
          overrideRadius: CGFloat? = nil) {
        guard screenFrame.width >= 200, screenFrame.height >= 200 else { return nil }
        let maxRadius = min(screenFrame.width, screenFrame.height) / 4
        let rawRadius: CGFloat
        if let overrideRadius, overrideRadius > 0 {
            rawRadius = overrideRadius
        } else if physicalWidthMM > 0 {
            let ptPerMM = screenFrame.width / physicalWidthMM
            rawRadius = (Self.defaultPhysicalRadiusMM * ptPerMM).rounded()
        } else {
            rawRadius = 17
        }

        let clamped = min(max(rawRadius, 4), maxRadius)
        let extent = ceil(clamped * Self.continuousExtentMultiplier) + 2

        self.radius = clamped
        self.cornerExtent = extent
        self.bottomLeftWindowFrame = CGRect(
            x: screenFrame.minX,
            y: screenFrame.minY,
            width: extent,
            height: extent
        )
        self.bottomRightWindowFrame = CGRect(
            x: screenFrame.maxX - extent,
            y: screenFrame.minY,
            width: extent,
            height: extent
        )
    }

    /// Reference rounded-rect positioned in corner-window-local coordinates so only the target
    /// bottom corner's continuous curve intersects `0..<cornerExtent`.
    func maskRoundedRect(for corner: ScreenCornerSide) -> CGRect {
        let side = max(cornerExtent * 4, 200)
        switch corner {
        case .bottomLeft:
            return CGRect(x: 0, y: 0, width: side, height: side)
        case .bottomRight:
            return CGRect(x: cornerExtent - side, y: 0, width: side, height: side)
        }
    }
}

enum ScreenCornerSide: Hashable {
    case bottomLeft
    case bottomRight
}

/// Paints a single black outer continuous-squircle corner mask matching Apple's display bezel.
final class ScreenCornerView: NSView {
    private var side: ScreenCornerSide
    private var geometry: ScreenCornerGeometry?

    init(side: ScreenCornerSide) {
        self.side = side
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override var isOpaque: Bool { false }

    func configure(geometry: ScreenCornerGeometry) {
        self.geometry = geometry
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        guard let geometry else { return }

        let innerRect = geometry.maskRoundedRect(for: side)
        let innerPath = Path(roundedRect: innerRect,
                             cornerRadius: geometry.radius,
                             style: .continuous).cgPath

        let maskPath = CGMutablePath()
        maskPath.addRect(bounds)
        maskPath.addPath(innerPath)

        ctx.saveGState()
        ctx.addPath(maskPath)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }
}

/// Tiny click-through window pinned above regular UI, the Dock, and Full-Screen apps so the
/// built-in display's bottom corners stay visually rounded like the physical top bezel.
final class ScreenCornerWindow: NSWindow {
    let cornerView: ScreenCornerView

    init(side: ScreenCornerSide) {
        self.cornerView = ScreenCornerView(side: side)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 32, height: 32),
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        isMovable = false
        canHide = false
        hidesOnDeactivate = false
        animationBehavior = .none
        // Keep screenshots and screen shares symmetric rectangles (matching the physical top
        // corners, which macOS does not bake into captures).
        sharingType = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        collectionBehavior = [
            .canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle, .fullScreenDisallowsTiling,
        ]
        contentView = cornerView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Keeps bottom-left and bottom-right corner masks on every built-in display when enabled.
@MainActor
final class ScreenCornerOverlayController {
    private struct Pair {
        let bottomLeft: ScreenCornerWindow
        let bottomRight: ScreenCornerWindow
    }

    private var pairs: [String: Pair] = [:]
    private var enabled = false
    private var suspended = false
    private var overrideRadius: CGFloat?

    func setEnabled(_ enabled: Bool, overrideRadius: CGFloat?) {
        self.enabled = enabled
        self.overrideRadius = overrideRadius
        if enabled {
            rebuildAll()
        } else {
            tearDown()
        }
    }

    func setSuspended(_ suspended: Bool) {
        self.suspended = suspended
        if suspended {
            for pair in pairs.values {
                pair.bottomLeft.orderOut(nil)
                pair.bottomRight.orderOut(nil)
            }
        } else if enabled {
            rebuildAll()
        }
    }

    func rebuildAll() {
        guard enabled, !suspended else {
            for pair in pairs.values {
                pair.bottomLeft.orderOut(nil)
                pair.bottomRight.orderOut(nil)
            }
            return
        }

        var seen = Set<String>()
        for screen in NSScreen.screens {
            guard let displayID = Self.displayID(for: screen),
                  CGDisplayIsBuiltin(displayID) != 0 else { continue }
            let physicalWidthMM = CGDisplayScreenSize(displayID).width
            guard let geometry = ScreenCornerGeometry(
                screenFrame: screen.frame,
                physicalWidthMM: physicalWidthMM,
                overrideRadius: overrideRadius
            ) else { continue }

            let key = Self.displayKey(for: displayID)
            seen.insert(key)

            let pair = pairs[key] ?? {
                let created = Pair(bottomLeft: ScreenCornerWindow(side: .bottomLeft),
                                   bottomRight: ScreenCornerWindow(side: .bottomRight))
                pairs[key] = created
                return created
            }()

            updateWindow(pair.bottomLeft, frame: geometry.bottomLeftWindowFrame, geometry: geometry)
            updateWindow(pair.bottomRight, frame: geometry.bottomRightWindowFrame, geometry: geometry)
        }

        for (key, pair) in pairs where !seen.contains(key) {
            pair.bottomLeft.orderOut(nil)
            pair.bottomRight.orderOut(nil)
            pairs[key] = nil
        }
    }

    func tearDown() {
        enabled = false
        for pair in pairs.values {
            pair.bottomLeft.orderOut(nil)
            pair.bottomRight.orderOut(nil)
        }
        pairs.removeAll()
    }

    private func updateWindow(_ window: ScreenCornerWindow,
                              frame: CGRect,
                              geometry: ScreenCornerGeometry) {
        if window.frame != frame {
            window.setFrame(frame, display: false)
        }
        window.cornerView.frame = NSRect(origin: .zero, size: frame.size)
        window.cornerView.configure(geometry: geometry)
        if !window.isVisible {
            window.orderFrontRegardless()
        }
    }

    private static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(num.uint32Value)
    }

    private static func displayKey(for displayID: CGDirectDisplayID) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID) else {
            return String(displayID)
        }
        return CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
    }
}
