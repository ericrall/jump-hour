import CoreGraphics

/// Places a string along a circular arc, glyph by glyph. The string's centre lands on
/// `centerAngle`, and each glyph is turned to sit tangent to the circle it rides.
enum ArcTextLayout {
    struct Placed {
        /// Mid-angle of each drawn glyph, in radians, measured clockwise from twelve o'clock.
        let angles: [CGFloat]
        /// How many characters of the source string were used (the rest were dropped for the ellipsis).
        let characters: Int
        let truncated: Bool
        let span: CGFloat
    }

    /// - Parameters:
    ///   - widths: each character's advance width at the current font size.
    ///   - radius: the arc's centreline radius.
    ///   - centerAngle: the angle the string's centre should sit on.
    ///   - maxSpan: the widest arc the string may use, in radians.
    ///   - ellipsisWidth: the advance width of "…", used when the string has to be cut.
    static func place(widths: [CGFloat], radius: CGFloat, centerAngle: CGFloat,
                      maxSpan: CGFloat, ellipsisWidth: CGFloat) -> Placed {
        precondition(radius > 0)
        var angles: [CGFloat] = []
        var span: CGFloat = 0
        for width in widths {
            let step = width / radius
            span += step
            angles.append(step)
        }
        if angles.isEmpty {
            return Placed(angles: [], characters: 0, truncated: false, span: 0)
        }
        if span <= maxSpan {
            let start = centerAngle - span / 2
            var cursor = start
            var mids: [CGFloat] = []
            for step in angles {
                mids.append(cursor + step / 2)
                cursor += step
            }
            return Placed(angles: mids, characters: widths.count, truncated: false, span: span)
        }
        // Too wide: keep the longest prefix that fits together with an ellipsis.
        let ellipsisStep = ellipsisWidth / radius
        let budget = maxSpan - ellipsisStep
        var used = 0
        var usedSpan: CGFloat = 0
        for width in widths {
            let step = width / radius
            guard usedSpan + step <= budget else { break }
            usedSpan += step
            used += 1
        }
        let spanTotal = usedSpan + ellipsisStep
        var cursor = centerAngle - spanTotal / 2
        var mids: [CGFloat] = []
        for width in widths.prefix(used) {
            let step = width / radius
            mids.append(cursor + step / 2)
            cursor += step
        }
        mids.append(cursor + ellipsisStep / 2)
        return Placed(angles: mids, characters: used, truncated: true, span: spanTotal)
    }
}
