import AppKit

/// Draws the icon on top of the menu bar of one display. Same tinting trick as `ClockIconView`:
/// the renderer produces a template image, and the label colour is painted over its pixels.
final class DisplayIconView: NSView {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }
    /// Nil paints the system's label colour (monochrome); a colour keeps the icon's own ink.
    var ink: NSColor?
    /// Whether the ink is adjusted for contrast against the bar. Black means black.
    var adaptsInk = true
    var minuteDot: MinuteDot?
    var minuteHand: MinuteHandPaint? {
        didSet { needsDisplay = true }
    }
    /// The coloured disc under the template when the minute hand has a chosen colour.
    var underlayImage: NSImage? {
        didSet { needsDisplay = true }
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let image else { return }
        let size = image.size
        let frame = NSRect(x: (bounds.width - size.width) / 2,
                           y: (bounds.height - size.height) / 2,
                           width: size.width,
                           height: size.height)
        let side = min(size.width, size.height)
        let tint = (adaptsInk ? ink?.menuBarInk(for: effectiveAppearance) : ink) ?? NSColor.labelColor
        MenuBarIconCompositor.draw(template: image, underlay: underlayImage, in: frame, tint: tint,
                                   bead: minuteDot, hand: minuteHand, side: side)
    }
}

/// A click-through window sitting on one display's menu bar. The real status item stays underneath
/// as the click target (a click on its clone swaps it in and delivers `mouseDown`), so this window
/// never handles events.
final class MenuBarOverlayWindow: NSWindow {
    let iconView = DisplayIconView(frame: .zero)

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 60, height: 30),
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [
            .canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle, .fullScreenDisallowsTiling,
        ]
        contentView = iconView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Keeps one overlay window per display, showing that display's own icon.
final class MenuBarOverlayController {
    private var windows: [String: MenuBarOverlayWindow] = [:]
    private var visible = true

    /// Rebuild or move the overlays. Keys are display UUIDs; displays that are gone lose their
    /// window.
    func update(_ items: [(key: String, frame: CGRect, image: NSImage?, underlay: NSImage?,
                           appearance: NSAppearance?, dot: MinuteDot?, hand: MinuteHandPaint?,
                           ink: NSColor?, adaptsInk: Bool)]) {
        var seen = Set<String>()
        for item in items {
            seen.insert(item.key)
            let window = windows[item.key] ?? {
                let new = MenuBarOverlayWindow()
                windows[item.key] = new
                return new
            }()
            // Resolve the label colour the way that display's bar does: the overlay is not inside
            // the menu bar's window, so it must be told which appearance to match. Each display has
            // its own — the focused display's bar is vibrant, the others are the plain material.
            if let appearance = item.appearance, window.appearance?.name != appearance.name {
                window.appearance = appearance
            }
            window.iconView.image = item.image
            window.iconView.underlayImage = item.underlay
            window.iconView.ink = item.ink
            window.iconView.adaptsInk = item.adaptsInk
            window.iconView.minuteDot = item.dot
            window.iconView.minuteHand = item.hand
            if window.frame != item.frame {
                window.setFrame(item.frame, display: true)
            }
            if visible && !window.isVisible {
                window.orderFrontRegardless()
            }
        }
        for (key, window) in windows where !seen.contains(key) {
            window.orderOut(nil)
            windows[key] = nil
        }
    }

    func hide() {
        visible = false
        for window in windows.values { window.orderOut(nil) }
    }

    func show() {
        visible = true
        for window in windows.values where !window.isVisible { window.orderFrontRegardless() }
    }

    func removeAll() {
        for window in windows.values { window.orderOut(nil) }
        windows.removeAll()
    }

    /// A stable key for a display: the CoreGraphics display UUID, not the localized name.
    static func displayKey(for screen: NSScreen) -> String {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(number)) else {
            return String(number)
        }
        return CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
    }

    static func barHeight(for screen: NSScreen) -> CGFloat {
        screen.frame.maxY - screen.visibleFrame.maxY
    }
}

/// Whether the menu bar is actually on screen. With "Automatically hide and show the menu bar" the
/// overlays must hide with it; the WindowServer's menu-bar windows are the only public signal.
enum MenuBarVisibility {
    private static let keyOwnerName = Unmanaged.passUnretained(kCGWindowOwnerName).toOpaque()
    private static let keyWindowName = Unmanaged.passUnretained(kCGWindowName).toOpaque()
    private static let keyLayer = Unmanaged.passUnretained(kCGWindowLayer).toOpaque()

    static var autoHides: Bool {
        let value = CFPreferencesCopyAppValue("_HIHideMenuBar" as CFString, kCFPreferencesAnyApplication)
        return (value as? Bool) ?? false
    }

    static func isVisible() -> Bool {
        guard let cfList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) else { return true }
        let count = CFArrayGetCount(cfList)
        for i in 0..<count {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(cfList, i), to: CFDictionary.self)
            guard let rawLayer = CFDictionaryGetValue(dict, keyLayer) else { continue }
            let layer = Unmanaged<NSNumber>.fromOpaque(rawLayer).takeUnretainedValue().intValue
            guard layer == 24 else { continue }
            guard let rawOwner = CFDictionaryGetValue(dict, keyOwnerName),
                  let rawName = CFDictionaryGetValue(dict, keyWindowName) else { continue }
            let owner = Unmanaged<CFString>.fromOpaque(rawOwner).takeUnretainedValue() as String
            let name = Unmanaged<CFString>.fromOpaque(rawName).takeUnretainedValue() as String
            if owner == "Window Server" && name == "Menubar" {
                return true
            }
        }
        return false
    }
}
