import AppKit

/// Draws the status item's icon in a custom view instead of assigning
/// `statusItem.button.image`.
///
/// Why: macOS dims status-bar images (and titles) on a menu bar whose display is not
/// the focused one. Content drawn by a subview stays at full opacity, which is how the
/// other menu-bar apps on this machine behave. The image is the same template image the
/// icon renderer produces; template images are not auto-tinted in a custom view, so the
/// label colour is painted over the icon's pixels with `.sourceAtop`.
final class ClockIconView: NSView {
    private var image: NSImage?
    private var trackingAreaRef: NSTrackingArea?
    /// The ink the icon is painted in. Nil means the system's label colour, which is what makes
    /// the icon monochrome on the menu bar; a colour keeps the icon in its own colour.
    var ink: NSColor?
    /// Whether the ink is adjusted for contrast against the bar. Black means black.
    var adaptsInk = true
    /// Set when the red bead replaces the minute hand.
    var minuteDot: MinuteDot?
    var minuteHand: MinuteHandPaint? {
        didSet { needsDisplay = true }
    }
    /// The coloured disc under the template when the minute hand has a chosen colour.
    var underlayImage: NSImage? {
        didSet { needsDisplay = true }
    }

    /// The view sits above the button, so it has to forward the click that opens the menu.
    var onClick: (() -> Void)?
    /// Right-click or ⌘/⌃-click always opens jump hour's own settings panel.
    var onSecondaryClick: (() -> Void)?
    /// The menu bar changed between light and dark: the overlays' tint must be resolved again.
    var onAppearanceChange: (() -> Void)?

    override var isFlipped: Bool { false }

    func setImage(_ image: NSImage?) {
        self.image = image
        needsDisplay = true
    }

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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
    }

    override func mouseExited(with event: NSEvent) {
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) {
            onSecondaryClick?()
        } else {
            onClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onSecondaryClick?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        onAppearanceChange?()
    }
}
