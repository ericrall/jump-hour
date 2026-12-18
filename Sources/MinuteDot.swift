import AppKit

/// Carries a bead ink through the menu item's `representedObject`.
final class DotInkChoice: NSObject {
    let ink: MinuteDot.Ink
    init(ink: MinuteDot.Ink) { self.ink = ink }
}

/// A bead on the rim marking the minute, drawn over the icon instead of a hand. It is painted by
/// the icon views rather than baked into the image: the menu-bar image is a template and the
/// system tints every pixel of it, which would turn the bead into the bar's ink.
struct MinuteDot {
    enum Ink {
        case colour(NSColor)
        /// The bead is the icon's own ink: a hole through a filled disc, the bar's colour when
        /// the icon is an outline — the same treatment the hour digits get.
        case invert
    }

    /// Where and how big the bead is, straight from the dial plan.
    let plan: BeadPlan
    /// The minute, as a fraction of the hour (0 = twelve o'clock).
    var fraction: CGFloat
    var ink: Ink = .colour(.systemRed)
    /// Inverted beads cut a hole only when there is a disc to cut.
    var punchesHole = false

    /// The plan's distances are already in points for the face's side, which is the icon's side.
    func center(in bounds: NSRect, side: CGFloat) -> NSPoint {
        let angle = fraction * 2 * .pi
        return NSPoint(x: bounds.midX + sin(angle) * plan.orbit,
                       y: bounds.midY + cos(angle) * plan.orbit)
    }

    func draw(in bounds: NSRect, side: CGFloat) {
        let centre = center(in: bounds, side: side)
        let r = plan.radius
        let rect = NSRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)
        switch ink {
        case .colour(let colour):
            colour.setFill()
            NSBezierPath(ovalIn: rect).fill()
        case .invert where punchesHole:
            guard let context = NSGraphicsContext.current else { return }
            let saved = context.compositingOperation
            context.compositingOperation = .destinationOut
            NSBezierPath(ovalIn: rect).fill()
            context.compositingOperation = saved
        case .invert:
            NSColor.labelColor.setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
    }
}

/// The minute hand painted in a chosen colour on the outline face. The filled face uses a
/// coloured disc underlay instead, so the template's own hand cut-out shapes the colour.
struct MinuteHandPaint {
    var base: CGFloat
    var tip: CGFloat
    var width: CGFloat
    var fraction: CGFloat
    var color: NSColor

    func draw(in bounds: NSRect) {
        let angle = fraction * 2 * .pi
        let centre = NSPoint(x: bounds.midX, y: bounds.midY)
        let ux = sin(angle), uy = cos(angle)
        guard tip > base, let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }
        let path = NSBezierPath()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.move(to: NSPoint(x: centre.x + ux * base, y: centre.y + uy * base))
        path.line(to: NSPoint(x: centre.x + ux * tip, y: centre.y + uy * tip))
        color.setStroke()
        path.stroke()
    }
}
