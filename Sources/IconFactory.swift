import AppKit

/// Rasterises the dial into the template image the status item shows.
///
/// The image is rendered at the host display's backing scale into a point-sized
/// representation, so it is pixel-crisp at 1x and 2x. Template mode makes the
/// system tint it for a light bar, a dark bar and the highlighted (menu-open)
/// state; we never resolve a menu-bar colour ourselves.
enum IconFactory {
    static let side: CGFloat = IconSizing.standard

    static func icon(
        hourText: String,
        minuteFraction: CGFloat,
        scale: CGFloat,
        side: CGFloat = IconFactory.side,
        ink: DialInk = .template,
        metrics: DialMetrics = .standard,
        filled: Bool = false,
        drawsHand: Bool = true,
        invertBead: BeadPlan? = nil,
        isTemplate: Bool = true
    ) -> NSImage {
        let size = NSSize(width: side, height: side)
        let pixelsWide = max(1, Int((size.width * scale).rounded()))
        let pixelsHigh = max(1, Int((size.height * scale).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else {
            return NSImage(size: size)
        }

        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let cg = context.cgContext
        cg.scaleBy(x: scale, y: scale)
        cg.clear(CGRect(x: 0, y: 0, width: size.width, height: size.height))

        do {
            // Filled is the only circle: unfilled is the bare tile.
            let frame: DialFrame = filled ? .disc : .none
            let face = DialFace(side: side, hourText: hourText, minuteFraction: minuteFraction,
                                frame: frame, inkMode: filled ? .knockout : .ink, hand: .stem,
                                showsRing: false, tokens: metrics,
                                beadRadiusFraction: metrics.beadRadiusFraction,
                                measure: { text, size, twoDigit in
                                    DialRenderer.measure(text, size: size, twoDigit: twoDigit,
                                                         metrics: metrics)
                                })
            DialRenderer.paint(plan: DialComposer.plan(face), in: context, ink: ink,
                               hourText: hourText, drawsHand: drawsHand)
        }

        if let invertBead {
            // The self-coloured bead is a hole in the template, like the digits: the system tints
            // the alpha, so a cleared circle shows the bar and stays "inverted" on any bar. It
            // cannot be painted by the view — a cut in the view would reveal the button's tinted
            // image, not the bar.
            let angle = minuteFraction * 2 * .pi
            // The plan's distances are already points for this side.
            let centre = CGPoint(x: side / 2 + sin(angle) * invertBead.orbit,
                                 y: side / 2 + cos(angle) * invertBead.orbit)
            let r = invertBead.radius
            context.cgContext.setBlendMode(.clear)
            context.cgContext.fillEllipse(in: CGRect(x: centre.x - r, y: centre.y - r,
                                                     width: r * 2, height: r * 2))
            context.cgContext.setBlendMode(.normal)
        }

        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = isTemplate
        return image
    }

    /// The coloured disc that sits under the filled template: the chosen colour, with the digits
    /// cut out. The template's hand cut-out is what lets the colour show through, so the hand is
    /// deliberately not punched out of this layer.
    static func colorUnderlay(hourText: String, minuteFraction: CGFloat, scale: CGFloat,
                              side: CGFloat = IconFactory.side, color: NSColor,
                              metrics: DialMetrics = .standard) -> NSImage {
        let ink = DialInk(numeral: color, hand: color, ring: color)
        return icon(hourText: hourText, minuteFraction: minuteFraction, scale: scale,
                    side: side, ink: ink, metrics: metrics, filled: true,
                    drawsHand: false, invertBead: nil, isTemplate: false)
    }
}
