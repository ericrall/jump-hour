import AppKit

// Visual + measurement gate for the dial. Writes PNG contact sheets into the
// directory given as argv[1] (default: build/sheets) and asserts the layout rules
// stated in docs/DESIGN.md.

_ = NSApplication.shared

var failed = 0
func check(_ ok: Bool, _ name: String) {
    if ok {
        print("ok   \(name)")
    } else {
        print("FAIL \(name)")
        failed += 1
    }
}

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/sheets"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

// ---------------------------------------------------------------- measurement

struct Measurements {
    let capHeight: CGFloat
    let widestHalfWidth: CGFloat
    let ringInner: CGFloat
    let handInner: CGFloat
    let handOuterReach: CGFloat
    let halo: CGFloat
    let stroke: CGFloat
}

/// One- and two-digit worst cases. Two-digit hours are set smaller (see
/// `DialMetrics.numeralFontSizeTwoDigit`), so they are measured on their own layout.
func measure(_ metrics: DialMetrics, side: CGFloat = 22, twoDigitHour: Bool = false) -> Measurements {
    let numeralMeasure: NumeralMeasure = { text, size, two in
        DialRenderer.measure(text, size: size, twoDigit: two, metrics: metrics)
    }
    let tokenSize = (twoDigitHour ? metrics.numeralFontSizeTwoDigit : metrics.numeralFontSize) * side
    var widest: CGFloat = 0
    var cap: CGFloat = 0
    var seen = Set<String>()
    for hour in 0...23 {
        for use24 in [false, true] {
            let text = DialMath.hourText(hour: hour, use24Hour: use24)
            if seen.contains(text) { continue }
            seen.insert(text)
            guard (text.count > 1) == twoDigitHour else { continue }
            let m = numeralMeasure(text, tokenSize, twoDigitHour)
            if m.capHeight > cap { cap = m.capHeight }
            widest = max(widest, m.width / 2)
        }
    }
    if cap == 0 {
        let m = numeralMeasure("12", tokenSize, true)
        cap = m.capHeight
        widest = m.width / 2
    }
    // The ring face at 3 o'clock: the widest numeral angle, and the one the checks care about.
    let face = DialFace(side: side, hourText: twoDigitHour ? "12" : "1", minuteFraction: 0.25,
                        frame: .circle, inkMode: .ink, hand: .stem, showsRing: true,
                        tokens: metrics, beadRadiusFraction: metrics.beadRadiusFraction,
                        measure: numeralMeasure)
    let plan = DialComposer.plan(face)
    return Measurements(capHeight: cap,
                        widestHalfWidth: widest,
                        ringInner: plan.reach.ringRadius - plan.reach.ringWidth / 2,
                        handInner: plan.hand?.base ?? 0,
                        handOuterReach: plan.handReach(0.25 * 2 * .pi),
                        halo: plan.halo,
                        stroke: plan.halo)
}

let variants: [(String, DialMetrics)] = [
    ("standard  outer-half hand under a big numeral", DialMetrics.standard),
    ("alt A  shorter hand (outer third)", {
        var m = DialMetrics(); m.handInnerRadius = 0.30; return m
    }()),
    ("alt B  hand from the middle (previous)", {
        var m = DialMetrics(); m.handInnerRadius = 0.0; return m
    }()),
]

for (name, metrics) in variants {
    let m = measure(metrics)
    print(String(format: "%-40@ cap %.2f pt (%.1f%%)  widest half %.2f  ring inner %.2f  halo %.2f pt",
                 name as NSString, m.capHeight, 100 * m.capHeight / 22,
                 m.widestHalfWidth, m.ringInner, m.halo))
}

// ------------------------------------------------------------------ rendering

func writePNG(_ rep: NSBitmapImageRep, _ name: String) {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        print("FAIL could not encode \(name)")
        failed += 1
        return
    }
    let path = "\(outDir)/\(name)"
    do {
        try data.write(to: URL(fileURLWithPath: path))
        print("wrote \(path)")
    } catch {
        print("FAIL write \(path): \(error)")
        failed += 1
    }
}

func sheet(width: Int, height: Int, background: NSColor, _ draw: (NSGraphicsContext) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                              isPlanar: false, colorSpaceName: .deviceRGB,
                              bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .none
    background.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    draw(ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

/// Like `sheet`, but the drawing units are points and the bitmap is rendered at `scale`.
func scaledSheet(width: CGFloat, height: CGFloat, scale: CGFloat, background: NSColor,
                 _ draw: (NSGraphicsContext) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                               pixelsWide: Int((width * scale).rounded()),
                               pixelsHigh: Int((height * scale).rounded()),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    background.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    draw(ctx)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

/// The real 22 pt / 2x icon, blown up 4x with no interpolation, so a review sees
/// exactly the pixels the menu bar gets.
func icon(at text: String, minute: Int, ink: DialInk, scale: CGFloat = 2,
          metrics: DialMetrics = .standard, filled: Bool = false) -> NSImage {
    IconFactory.icon(hourText: text, minuteFraction: DialMath.minuteFraction(minute: minute),
                     scale: scale, ink: ink, metrics: metrics, filled: filled)
}

func drawSamples(ink: DialInk, metrics: DialMetrics, at origin: CGPoint, tile: CGFloat, gap: CGFloat,
                 filled: Bool = false) {
    let samples: [(String, Int)] = [("12", 0), ("1", 30), ("8", 45), ("11", 15), ("10", 52), ("9", 0)]
    var x = origin.x
    for (text, minute) in samples {
        icon(at: text, minute: minute, ink: ink, metrics: metrics, filled: filled)
            .draw(in: NSRect(x: x, y: origin.y, width: tile, height: tile))
        x += tile + gap
    }
}

// One row per variant, on the dark bar, so the trade-off is directly comparable.
do {
    let tile: CGFloat = 88
    let gap: CGFloat = 8
    let labelWidth: CGFloat = 420
    let rowHeight: CGFloat = tile + 14
    let width = Int(10 + labelWidth + 6 * (tile + gap))
    let height = Int(12 + CGFloat(variants.count) * rowHeight)
    let rep = sheet(width: width, height: height, background: NSColor(calibratedWhite: 0.09, alpha: 1)) { _ in
        var y = CGFloat(height) - 12 - tile
        for (name, metrics) in variants {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 24, weight: .medium),
                .foregroundColor: NSColor.white,
            ]
            (name as NSString).draw(at: NSPoint(x: 10, y: y + 30), withAttributes: attrs)
            drawSamples(ink: .white, metrics: metrics, at: CGPoint(x: 10 + labelWidth, y: y), tile: tile, gap: gap)
            y -= rowHeight
        }
    }
    writePNG(rep, "variants-dark.png")
}

// 8x inspection of two telling times per variant: hand clear of the numeral (12:10)
// and the worst case (8:45, hand horizontal at the widest part of the digits).
do {
    let tile: CGFloat = 176
    let gap: CGFloat = 10
    let labelWidth: CGFloat = 420
    let rowHeight: CGFloat = tile + 12
    let width = Int(10 + labelWidth + 2 * (tile + gap))
    let height = Int(12 + CGFloat(variants.count) * rowHeight)
    let rep = sheet(width: width, height: height, background: NSColor(calibratedWhite: 0.09, alpha: 1)) { _ in
        var y = CGFloat(height) - 12 - tile
        for (name, metrics) in variants {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 22, weight: .medium),
                .foregroundColor: NSColor.white,
            ]
            (name as NSString).draw(at: NSPoint(x: 10, y: y + 70), withAttributes: attrs)
            icon(at: "12", minute: 10, ink: .white, metrics: metrics)
                .draw(in: NSRect(x: 10 + labelWidth, y: y, width: tile, height: tile))
            icon(at: "8", minute: 45, ink: .white, metrics: metrics)
                .draw(in: NSRect(x: 10 + labelWidth + tile + gap, y: y, width: tile, height: tile))
            y -= rowHeight
        }
    }
    writePNG(rep, "variants-zoom.png")
}

// Stress cases at 8x: the hand at 12 o'clock runs straight between the digits of "12",
// and at 3 o'clock it exits through the widest pair.
do {
    let cases: [(String, Int)] = [("12", 0), ("10", 0), ("8", 0), ("08", 0)]
    let tile: CGFloat = 176
    let gap: CGFloat = 10
    let width = Int(10 + CGFloat(cases.count) * (tile + gap))
    let rep = sheet(width: width, height: 200, background: NSColor(calibratedWhite: 0.09, alpha: 1)) { _ in
        var x: CGFloat = 10
        for (text, minute) in cases {
            icon(at: text, minute: minute, ink: .white)
                .draw(in: NSRect(x: x, y: 12, width: tile, height: tile))
            x += tile + gap
        }
    }
    writePNG(rep, "stress.png")
}

// The chosen standard, all 12 hours, on dark / light / highlighted bars.
let hours12: [(String, Int)] = (1...12).map { (DialMath.hourText(hour: $0, use24Hour: false), ($0 * 5) % 60) }
let hours24: [(String, Int)] = [0, 6, 13, 16, 19, 23].map { (DialMath.hourText(hour: $0, use24Hour: true), ($0 * 5) % 60) }

func bar(_ name: String, background: NSColor, ink: DialInk, items: [(String, Int)], showTime: String,
         filled: Bool = false) {
    let tile: CGFloat = 88
    let textWidth: CGFloat = 220
    let gap: CGFloat = 8
    let width = Int(10 + CGFloat(items.count) * (tile + gap) + textWidth)
    let height = 96 + 16
    let rep = sheet(width: width, height: height, background: background) { _ in
        var x: CGFloat = 10
        for (text, minute) in items {
            icon(at: text, minute: minute, ink: ink, filled: filled)
                .draw(in: NSRect(x: x, y: 16, width: tile, height: tile))
            x += tile + gap
        }
        // Reference: the built-in digital clock's type size, 4x.
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 52, weight: .regular),
            .foregroundColor: ink.numeral,
        ]
        let size = (showTime as NSString).size(withAttributes: attrs)
        let y = 16 + (tile - size.height) / 2
        (showTime as NSString).draw(at: NSPoint(x: x + 12, y: y), withAttributes: attrs)
    }
    writePNG(rep, name)
}

bar("bar-dark.png", background: NSColor(calibratedWhite: 0.09, alpha: 1), ink: .white,
    items: hours12, showTime: "1:45")
bar("bar-light.png", background: NSColor(calibratedWhite: 0.96, alpha: 1), ink: .template,
    items: hours12, showTime: "1:45")
bar("bar-highlight.png", background: NSColor(calibratedRed: 0.0, green: 0.4, blue: 0.85, alpha: 1), ink: .white,
    items: hours12, showTime: "1:45")
bar("bar-24h-dark.png", background: NSColor(calibratedWhite: 0.09, alpha: 1), ink: .white,
    items: hours24, showTime: "13:45")

// The filled (inverted) style: solid disc, numeral and hand knocked out.
bar("bar-filled-dark.png", background: NSColor(calibratedWhite: 0.09, alpha: 1), ink: .white,
    items: hours12, showTime: "1:45", filled: true)
bar("bar-filled-light.png", background: NSColor(calibratedWhite: 0.96, alpha: 1), ink: .template,
    items: hours12, showTime: "1:45", filled: true)

// The filled style's stress cases: the ink stroke around the numeral must keep the
// hand's slot off the number's hole.
do {
    let cases: [(String, Int)] = [("12", 0), ("10", 0), ("08", 0), ("3", 15)]
    let tile: CGFloat = 176
    let gap: CGFloat = 10
    let width = Int(10 + CGFloat(cases.count) * (tile + gap))
    let rep = sheet(width: width, height: 200, background: NSColor(calibratedWhite: 0.96, alpha: 1)) { _ in
        var x: CGFloat = 10
        for (text, minute) in cases {
            icon(at: text, minute: minute, ink: .template, filled: true)
                .draw(in: NSRect(x: x, y: 12, width: tile, height: tile))
            x += tile + gap
        }
    }
    writePNG(rep, "stress-filled.png")
}

// Filled-style separator: how thick the ink stroke around the number should be.
do {
    let widths: [(String, CGFloat)] = [("0.10 em", 0.10), ("0.16 em", 0.16), ("0.22 em", 0.22)]
    let cases: [(String, Int)] = [("8", 45), ("12", 0), ("3", 15)]
    let tile: CGFloat = 150
    let gap: CGFloat = 12
    let labelHeight: CGFloat = 26
    let rowGap: CGFloat = 14
    let width = Int(12 + 3 * (tile + gap))
    let rowHeight = labelHeight + tile + rowGap
    let height = Int(12 + CGFloat(widths.count) * rowHeight)
    let rep = sheet(width: width, height: height, background: NSColor(calibratedWhite: 0.96, alpha: 1)) { _ in
        for (index, entry) in widths.enumerated() {
            var metrics = DialMetrics.standard
            metrics.numeralHaloEm = entry.1
            let top = CGFloat(height) - 12 - CGFloat(index) * rowHeight
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 18, weight: .medium),
                .foregroundColor: NSColor.black,
            ]
            (entry.0 as NSString).draw(at: NSPoint(x: 12, y: top - 20), withAttributes: attrs)
            var x: CGFloat = 12
            for (text, minute) in cases {
                IconFactory.icon(hourText: text,
                                 minuteFraction: DialMath.minuteFraction(minute: minute),
                                 scale: 2, ink: .template, metrics: metrics, filled: true)
                    .draw(in: NSRect(x: x, y: top - labelHeight - tile, width: tile, height: tile))
                x += tile + gap
            }
        }
    }
    writePNG(rep, "stroke-widths.png")
}

// The coloured minute hand on the filled face: the colour must be cut into the template's hand
// slot, not painted over the disc. The direct template sheets above are unchanged; these go
// through the same compositor the menu-bar views and the panel preview use.
let handSuite = "com.theralls.hourring.render-sheet-hand"
let handDefaults = UserDefaults(suiteName: handSuite)!
handDefaults.removePersistentDomain(forName: handSuite)
handDefaults.set(true, forKey: "filledIcon")
handDefaults.set(false, forKey: "redDot")
handDefaults.set("0.98,0.36,0.30", forKey: "dotColor")
handDefaults.set("bar", forKey: "minuteHand")
handDefaults.set("bold", forKey: "numberWeight")
handDefaults.set(true, forKey: "roundedNumber")
let handPrefs = Preferences(defaults: handDefaults)

let invertSuite = handSuite + ".invert"
let invertDefaults = UserDefaults(suiteName: invertSuite)!
invertDefaults.removePersistentDomain(forName: invertSuite)
invertDefaults.set(true, forKey: "filledIcon")
invertDefaults.set(false, forKey: "redDot")
invertDefaults.set("invert", forKey: "dotColor")
invertDefaults.set("bar", forKey: "minuteHand")
invertDefaults.set("bold", forKey: "numberWeight")
invertDefaults.set(true, forKey: "roundedNumber")
let invertPrefs = Preferences(defaults: invertDefaults)

func drawComposited(_ prefs: Preferences, hour: String, minute: Int, filled: Bool,
                    barIsDark: Bool, scale: CGFloat, in frame: NSRect) {
    let fraction = DialMath.minuteFraction(minute: minute)
    let mark = MinuteMark.plan(prefs: prefs, side: frame.width, fraction: fraction,
                               filled: filled, barIsDark: barIsDark, hourText: hour)
    let template = IconFactory.icon(hourText: hour, minuteFraction: fraction, scale: scale,
                                    side: frame.width, metrics: MinuteMark.metrics(prefs: prefs),
                                    filled: filled, drawsHand: mark.drawsTemplateHand,
                                    invertBead: mark.invertBead)
    let underlay = mark.colorUnderlay.map { colour in
        IconFactory.colorUnderlay(hourText: hour, minuteFraction: fraction, scale: scale,
                                  side: frame.width, color: colour,
                                  metrics: MinuteMark.metrics(prefs: prefs))
    }
    MenuBarIconCompositor.draw(template: template, underlay: underlay, in: frame,
                               tint: barIsDark ? .white : .black,
                               bead: mark.bead, hand: mark.hand, side: frame.width)
}

let handCases: [(String, Int)] = [("12", 0), ("8", 45), ("10", 52), ("3", 15)]
let handSide: CGFloat = 88
let handScale: CGFloat = 4
let handGap: CGFloat = 10
let handPad: CGFloat = 10
let handWidth = handPad * 2 + CGFloat(handCases.count) * (handSide + handGap) - handGap
let handHeight = handSide + handPad * 2

func handSheet(_ prefs: Preferences, name: String, background: NSColor, barIsDark: Bool,
               scale: CGFloat = handScale) {
    let rep = scaledSheet(width: handWidth, height: handHeight, scale: scale,
                          background: background) { _ in
        var x = handPad
        for (hour, minute) in handCases {
            drawComposited(prefs, hour: hour, minute: minute, filled: true,
                           barIsDark: barIsDark, scale: scale,
                           in: NSRect(x: x, y: handPad, width: handSide, height: handSide))
            x += handSide + handGap
        }
    }
    writePNG(rep, name)
}

handSheet(handPrefs, name: "colored-hand-light.png",
          background: NSColor(calibratedWhite: 0.96, alpha: 1), barIsDark: false)
handSheet(handPrefs, name: "colored-hand-dark.png",
          background: NSColor(calibratedWhite: 0.09, alpha: 1), barIsDark: true)
handSheet(invertPrefs, name: "hand-invert-light.png",
          background: NSColor(calibratedWhite: 0.96, alpha: 1), barIsDark: false)
handSheet(handPrefs, name: "colored-hand-zoom.png",
          background: NSColor(calibratedWhite: 0.96, alpha: 1), barIsDark: false, scale: 8)

let colorPlan = MinuteMark.plan(prefs: handPrefs, side: 22, fraction: 0.25,
                                filled: true, barIsDark: false, hourText: "8")
check(colorPlan.drawsTemplateHand, "filled colour hand keeps the template's cut-out")
check(colorPlan.colorUnderlay != nil, "filled colour hand has a disc underlay")
check(colorPlan.hand == nil, "filled colour hand is not painted over the disc")
let outlinePlan = MinuteMark.plan(prefs: handPrefs, side: 22, fraction: 0.25,
                                  filled: false, barIsDark: false, hourText: "8")
check(!outlinePlan.drawsTemplateHand, "outline colour hand still omits the template hand")
check(outlinePlan.hand != nil && outlinePlan.colorUnderlay == nil,
      "outline colour hand stays over the template")
let invertPlan = MinuteMark.plan(prefs: invertPrefs, side: 22, fraction: 0.25,
                                 filled: true, barIsDark: false, hourText: "8")
check(invertPlan.drawsTemplateHand && invertPlan.hand == nil,
      "invert hand still comes only from the template")

// The chosen colour must show in the hand's slot and not in the numeral block.
let probeSide: CGFloat = 88
let probeScale: CGFloat = 4
let probeRep = scaledSheet(width: probeSide, height: probeSide, scale: probeScale,
                           background: .clear) { _ in
    drawComposited(handPrefs, hour: "8", minute: 15, filled: true, barIsDark: false,
                   scale: probeScale,
                   in: NSRect(x: 0, y: 0, width: probeSide, height: probeSide))
}
func isRed(_ color: NSColor?) -> Bool {
    guard let c = color?.usingColorSpace(.sRGB) else { return false }
    return c.redComponent > 0.7 && c.greenComponent < 0.45 && c.blueComponent < 0.45
}
var redInSlot = false
var redAtCentre = false
do {
    let centre = NSPoint(x: probeSide / 2, y: probeSide / 2)
    let theta = DialMath.minuteFraction(minute: 15) * 2 * .pi
    // The filled colour has no painted hand to read its base/tip from; sample a point on the
    // 3 o'clock hand's slot, between the numeral and the rim.
    let mid = probeSide * 0.36
    let px = Int((centre.x + sin(theta) * mid) * probeScale)
    let py = Int((centre.y + cos(theta) * mid) * probeScale)
    redInSlot = isRed(probeRep.colorAt(x: px, y: py))
    let cx = Int(centre.x * probeScale), cy = Int(centre.y * probeScale)
    let radius = Int(4 * probeScale)
    for yy in (cy - radius)...(cy + radius) {
        for xx in (cx - radius)...(cx + radius) where isRed(probeRep.colorAt(x: xx, y: yy)) {
            redAtCentre = true
        }
    }
}
check(redInSlot, "the chosen colour shows in the filled hand's slot")
check(!redAtCentre, "the chosen colour does not leak into the numeral")

// Hand positions at one hour, all 12 minutes, to check the sweep and the numeral.
let sweep: [(String, Int)] = (0..<12).map { ("3", $0 * 5) }
bar("sweep-dark.png", background: NSColor(calibratedWhite: 0.09, alpha: 1), ink: .white,
    items: sweep, showTime: "3:00")

// One icon at 1x (22 px) blown up 8x: the non-Retina worst case.
let oneX = IconFactory.icon(hourText: "12", minuteFraction: 0.25, scale: 1)
let oneXRep = sheet(width: 176, height: 176, background: NSColor(calibratedWhite: 0.96, alpha: 1)) { _ in
    oneX.draw(in: NSRect(x: 0, y: 0, width: 176, height: 176))
}
writePNG(oneXRep, "icon-1x-8up.png")

// The desktop glass widget: a 172 pt rounded tile with the widget metrics.
for (name, tint, ink) in [("widget-light.png", NSColor(calibratedWhite: 0.93, alpha: 1), DialInk.template),
                          ("widget-dark.png", NSColor(calibratedWhite: 0.14, alpha: 1), DialInk.white)] {
    let side: CGFloat = 172
    let scale: CGFloat = 2
    let px = Int(side * scale)
    let rep = sheet(width: px, height: px, background: NSColor(calibratedWhite: 0.55, alpha: 1)) { ctx in
        ctx.cgContext.scaleBy(x: scale, y: scale)
        let tile = NSBezierPath(roundedRect: NSRect(x: 4, y: 4, width: side - 8, height: side - 8),
                                xRadius: side * 0.22, yRadius: side * 0.22)
        tint.setFill()
        tile.fill()
        let faceSide = side - 40
        let tokens = DialMetrics.widget
        let face = DialFace(side: faceSide, hourText: "10", minuteFraction: 0.3,
                            frame: .circle, inkMode: .ink, hand: .stem, showsRing: true,
                            tokens: tokens, beadRadiusFraction: tokens.beadRadiusFraction,
                            measure: { text, size, two in
                                DialRenderer.measure(text, size: size, twoDigit: two, metrics: tokens)
                            })
        ctx.cgContext.saveGState()
        ctx.cgContext.translateBy(x: (side - faceSide) / 2, y: (side - faceSide) / 2)
        DialRenderer.paint(plan: DialComposer.plan(face), in: ctx, ink: ink, hourText: "10")
        ctx.cgContext.restoreGState()
    }
    writePNG(rep, name)
}


// The menu's digital time formatting (header, tooltip, accessibility label).
do {
    let fixed = Date(timeIntervalSince1970: 1_700_000_000)   // Tue, Nov 14 2023, 22:13 UTC
    let menu24 = TimeFormat.string(from: fixed, use24Hour: true)
    let menu12 = TimeFormat.string(from: fixed, use24Hour: false)
    print("menu clock 24h: \(menu24)  12h: \(menu12)")
    check(menu24.range(of: #"^\d{2}:\d{2}$"#, options: .regularExpression) != nil,
          "menu clock 24-hour is HH:mm with no meridiem")
    check(menu12.contains("AM") || menu12.contains("PM"), "menu clock 12-hour has a meridiem")
    let longDay = TimeFormat.longDay(from: fixed)
    print("menu date: \(longDay)")
    check(longDay.contains(","), "menu date is the long form with a comma")
}

// ---- the rules the chosen standard must satisfy ----
let standard = measure(.standard)
let haloHalf = standard.halo / 2
print(String(format: "\nstandard: cap %.2f pt (%.1f%%), widest half %.2f, ring inner %.2f, outline %.2f, separator %.2f, hand %.2f..%.2f",
             standard.capHeight, 100 * standard.capHeight / 22,
             standard.widestHalfWidth, standard.ringInner, standard.halo, standard.stroke,
             standard.handInner, standard.handOuterReach))
check(standard.capHeight >= 9.2, "one-digit cap height is at least 9.2 pt in the 22 pt tile")
check(standard.widestHalfWidth <= standard.ringInner - 0.25,
      "the widest numeral stays off the circle (its outline is clipped there)")
check(standard.halo >= standard.stroke,
      "the outline is at least as thick as the filled style's separator")
check(standard.handInner >= standard.handOuterReach / 2,
      "the hand starts past the middle of its own reach")
check(standard.handInner <= standard.handOuterReach * 0.75,
      "the hand still spans the outer part of the dial")
check(standard.handOuterReach <= 11, "hand does not clip the 22 pt tile")
check(standard.handOuterReach <= standard.ringInner,
      "the hand's cap stops at the ring's inner edge")
check(standard.halo >= 0.5, "numeral has a clear outline")

// ---- two-digit hours: smaller numeral, hand still visible at the worst angle ----
let twoDigit = measure(.standard, twoDigitHour: true)
print(String(format: "two-digit: cap %.2f pt (%.1f%%), widest half %.2f, hand %.2f..%.2f",
             twoDigit.capHeight, 100 * twoDigit.capHeight / 22,
             twoDigit.widestHalfWidth, twoDigit.handInner, twoDigit.handOuterReach))
check(twoDigit.capHeight >= 9.0, "two-digit cap matches the one-digit numeral (>= 9.0 pt)")
check(twoDigit.widestHalfWidth <= twoDigit.ringInner - 0.25,
      "the widest two-digit numeral stays off the circle")
check(twoDigit.handOuterReach <= 11, "two-digit hand does not clip the 22 pt tile")

/// Rasterised: at 15 minutes the hand points right, and a sample at 0.40 x S sits between
/// the numeral and the ring — only the hand can be inked there.
func handIsVisible(_ text: String, minute: Int, metrics: DialMetrics = .standard) -> Bool {
    let image = icon(at: text, minute: minute, ink: .white, scale: 2, metrics: metrics)
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff) else { return false }
    let w = rep.pixelsWide, h = rep.pixelsHigh
    let cx = CGFloat(w) / 2, cy = CGFloat(h) / 2
    // 0.40 x S from the centre, in pixels: S is w / 2 at the 2x raster.
    let sample = CGPoint(x: cx + 0.40 * CGFloat(w), y: cy)
    var hit = false
    for dy in -3...3 {
        for dx in -3...3 {
            let x = Int(sample.x) + dx, y = Int(sample.y) + dy
            guard x >= 0, y >= 0, x < w, y < h,
                  let c = rep.colorAt(x: x, y: y) else { continue }
            guard let rgb = c.usingColorSpace(.deviceRGB) else { continue }
            if rgb.alphaComponent > 0.5 && rgb.redComponent > 0.5 && rgb.greenComponent > 0.5
                && rgb.blueComponent > 0.5 { hit = true }
        }
    }
    return hit
}
check(handIsVisible("11", minute: 15), "the hand is visible beside '11' at the worst angle")
check(handIsVisible("12", minute: 15), "the hand is visible beside '12' at the worst angle")
check(handIsVisible("1", minute: 15), "the hand is visible beside '1' at the worst angle")


// The menu-bar icon is a template image: on its own the system tints it for the bar, which is
// the monochrome look. The "Colour" setting paints the icon's own ink over that template in the
// custom view instead - check both paths end up with the ink each is supposed to have.
func iconInk(_ ink: NSColor?) -> (red: CGFloat, green: CGFloat, blue: CGFloat, pixels: Int) {
    let view = ClockIconView(frame: NSRect(x: 0, y: 0, width: 44, height: 44))
    view.ink = ink
    view.adaptsInk = ink != .black
    view.setImage(IconFactory.icon(hourText: "9", minuteFraction: 0.4, scale: 2, side: 22,
                                   filled: false))
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return (0, 0, 0, 0) }
    view.cacheDisplay(in: view.bounds, to: rep)
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
    var n = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                  c.alphaComponent > 0.5 else { continue }
            r += c.redComponent; g += c.greenComponent; b += c.blueComponent; n += 1
        }
    }
    return n == 0 ? (0, 0, 0, 0) : (r / CGFloat(n), g / CGFloat(n), b / CGFloat(n), n)
}
let tint = iconInk(nil)
check(tint.pixels > 100 && abs(tint.red - tint.blue) < 0.05,
      "the default icon is tinted to a neutral colour (the system's monochrome look)")
let colour = iconInk(NSColor(srgbRed: 1, green: 0.35, blue: 0.3, alpha: 1))
check(colour.pixels > 100 && colour.red > 0.8 && colour.green < 0.4,
      "the Colour setting keeps the icon's own ink")
let black = iconInk(.black)
check(black.pixels > 100 && black.red < 0.15 && black.green < 0.15 && black.blue < 0.15,
      "the Black setting draws a black icon whatever the bar does")

// Pixel-centering gate: digits punched out of the filled disc must be centered to the pixel
// horizontally and vertically (zero CoreText baseline-quantization or stem-hinting drift).
func digitCenteringError(hour: String, rounded: Bool, weight: CGFloat, side: CGFloat, scale: CGFloat) -> (dx: Int, dy: Int) {
    var m = DialMetrics.standard
    m.numeralRounded = rounded
    m.numeralWeight = weight
    let img = IconFactory.icon(hourText: hour, minuteFraction: 0, scale: scale, side: side,
                               ink: .template, metrics: m, filled: true, drawsHand: false, isTemplate: false)
    guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return (99, 99) }
    let w = rep.pixelsWide, h = rep.pixelsHigh
    var dMinX = w, dMaxX = -1, dMinY = h, dMaxY = -1
    for y in 0..<h {
        for x in 0..<w where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) >= 0.5 {
            dMinX = min(dMinX, x); dMaxX = max(dMaxX, x)
            dMinY = min(dMinY, y); dMaxY = max(dMaxY, y)
        }
    }
    let cx = Double(dMinX + dMaxX) / 2.0, cy = Double(dMinY + dMaxY) / 2.0
    let r = Double(dMaxX - dMinX) / 2.0
    var gMinX = w, gMaxX = -1, gMinY = h, gMaxY = -1
    for y in dMinY...dMaxY {
        for x in dMinX...dMaxX where hypot(Double(x) - cx, Double(y) - cy) < r * 0.85 {
            if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 1) < 0.75 {
                gMinX = min(gMinX, x); gMaxX = max(gMaxX, x)
                gMinY = min(gMinY, y); gMaxY = max(gMaxY, y)
            }
        }
    }
    return ((gMinX - dMinX) - (dMaxX - gMaxX), (gMinY - dMinY) - (dMaxY - gMaxY))
}
var maxDX28 = 0, maxDY28 = 0, maxDX22 = 0, maxDY22 = 0
for rounded in [false, true] {
    let weight: CGFloat = rounded ? 0.23 : 0.4
    for hour in ["1","2","3","4","5","6","7","8","9","10","11","12"] {
        let e28 = digitCenteringError(hour: hour, rounded: rounded, weight: weight, side: 28, scale: 2)
        maxDX28 = max(maxDX28, abs(e28.dx)); maxDY28 = max(maxDY28, abs(e28.dy))
        let e22 = digitCenteringError(hour: hour, rounded: rounded, weight: weight, side: 22, scale: 2)
        maxDX22 = max(maxDX22, abs(e22.dx)); maxDY22 = max(maxDY22, abs(e22.dy))
    }
}
check(maxDX28 == 0 && maxDY28 == 0,
      "28 pt @ 2x filled digits are centered with 0 px error across 1..12 (max dX=\(maxDX28), dY=\(maxDY28))")
check(maxDX22 <= 1 && maxDY22 == 0,
      "22 pt @ 2x filled digits stay pixel-centered across 1..12 (max dX=\(maxDX22), dY=\(maxDY22))")

if failed > 0 {
    print("\n\(failed) check(s) failed")
    exit(1)
}
print("\nall render-sheet checks passed")
