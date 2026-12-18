import AppKit

/// Composes one menu-bar icon: an optional coloured disc underlay, the template tinted in an
/// isolated transparency layer, then the bead and any hand that belongs above the template.
///
/// On the filled face the underlay is a coloured disc with the digits cut out. The template on
/// top keeps the digits and hand cut out, so the colour shows through the hand slot. The underlay
/// ends at the disc edge, leaving the rim break to the bar. On the outline face there is no disc;
/// the coloured hand is drawn over the tinted template.
enum MenuBarIconCompositor {
    static func draw(template: NSImage, underlay: NSImage? = nil, in frame: NSRect,
                     tint: NSColor, bead: MinuteDot?, hand: MinuteHandPaint?, side: CGFloat) {
        guard let context = NSGraphicsContext.current else { return }

        underlay?.draw(in: frame)

        context.saveGraphicsState()
        let cg = context.cgContext
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        template.draw(in: frame)
        tint.set()
        frame.fill(using: .sourceAtop)
        cg.endTransparencyLayer()
        context.restoreGraphicsState()

        bead?.draw(in: frame, side: side)
        hand?.draw(in: frame)
    }
}
