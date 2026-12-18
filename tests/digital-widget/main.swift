import AppKit
import SwiftUI

// Verifies the split Digital Hour & Digital Minute widget faces across all dot modes
// (Hour: Half / Full / Off; Minute: Half / Off) at the unified designSide = 348:
// 1. Exhaustive glyph-bounds checks across all hours (1..12, 00..23) and minutes (00..59).
// 2. Rendered pixel assertions for Half edge-dot alignment, Full in-tile dots, Off no-dots,
//    digit shift directions, white-plate contrast, and Clear/Glass transparency.
// 3. Writes side-by-side contact sheets to build/sheets/ for visual review.

@MainActor
func run() {
    let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/sheets"
    try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

    var failed = 0
    func check(_ condition: Bool, _ name: String) {
        if condition {
            print("ok   \(name)")
        } else {
            print("FAIL \(name)")
            failed += 1
        }
    }

    let design = DigitalWidgetLayout.designSide
    var glyphCache: [Character: (path: CGPath, size: CGSize)] = [:]
    func glyph(_ ch: Character) -> (path: CGPath, size: CGSize) {
        if let hit = glyphCache[ch] { return hit }
        let g = HeroFont.glyph(ch, fontScale: DigitalWidgetLayout.fontScale,
                               widthScale: DigitalWidgetLayout.widthScale)!
        glyphCache[ch] = g
        return g
    }

    // ---- 1. Pure geometry checks: Half, Full, Top/Bottom Dot, Off ----
    let hHalf = DigitalWidgetLayout.make(side: .hour, text: "12", dots: .half) { glyph($0).size.width }
    let mHalf = DigitalWidgetLayout.make(side: .minute, text: "30", dots: .half) { glyph($0).size.width }
    let hFull = DigitalWidgetLayout.make(side: .hour, text: "12", dots: .full) { glyph($0).size.width }
    let hTop = DigitalWidgetLayout.make(side: .hour, text: "12", dots: .topDot) { glyph($0).size.width }
    let mBot = DigitalWidgetLayout.make(side: .minute, text: "30", dots: .bottomDot) { glyph($0).size.width }
    let hOff = DigitalWidgetLayout.make(side: .hour, text: "12", dots: .off) { glyph($0).size.width }
    let mOff = DigitalWidgetLayout.make(side: .minute, text: "30", dots: .off) { glyph($0).size.width }

    check(hHalf.orbCentres.count == 2 && mHalf.orbCentres.count == 2, "half mode: both halves place two dots")
    check(hFull.orbCentres.count == 2, "full mode: hour places two full dots")
    check(hTop.orbCentres.count == 1 && abs(hTop.orbCentres[0].y - DigitalWidgetLayout.orbYPositions[0]) < 0.001,
          "topDot mode: hour places only the top full dot")
    check(mBot.orbCentres.count == 1 && abs(mBot.orbCentres[0].y - DigitalWidgetLayout.orbYPositions[1]) < 0.001,
          "bottomDot mode: minute places only the bottom full dot")
    check(mBot.orbCentres[0].x - DigitalWidgetLayout.orbRadius >= 8,
          "bottomDot mode: minute dot fits completely inside left edge")
    check(hOff.orbCentres.isEmpty && mOff.orbCentres.isEmpty, "off mode: neither half places dots")
    check(hHalf.orbCentres.allSatisfy { abs($0.x - (design + DigitalWidgetLayout.halfDotOffset)) < 0.001 },
          "half mode: hour dots offset past right edge to account for widget gutter")
    check(mHalf.orbCentres.allSatisfy { abs($0.x - (-DigitalWidgetLayout.halfDotOffset)) < 0.001 },
          "half mode: minute dots offset past left edge to account for widget gutter")

    for i in 0..<2 {
        let hy = hHalf.orbCentres[i].y
        let my = mHalf.orbCentres[i].y
        check(abs(hy - my) < 0.001, "dot \(i) shares exact Y between hour and minute (\(hy))")
        let topFrac = (hy - DigitalWidgetLayout.orbRadius) / design
        let botFrac = (hy + DigitalWidgetLayout.orbRadius) / design
        check(topFrac > 0.24 && botFrac < 0.76,
              "dot \(i) stays strictly on flat vertical side (\(String(format: "%.2f..%.2f", topFrac, botFrac)))")
        let fullRight = hFull.orbCentres[i].x + DigitalWidgetLayout.orbRadius
        check(fullRight <= design - 8,
              "full mode: hour dot \(i) fits completely inside right edge (\(Int(fullRight)) <= \(Int(design - 8)))")
    }

    // Relative digit shifts at unified 348 scale:
    // Hour: Off (closest to right edge) > Half > Full (farthest left to make room for full dots).
    let hOffRight = hOff.digits.last!.x + hOff.digits.last!.width
    let hHalfRight = hHalf.digits.last!.x + hHalf.digits.last!.width
    let hFullRight = hFull.digits.last!.x + hFull.digits.last!.width
    check(hOffRight > hHalfRight && hHalfRight > hFullRight,
          "hour digits move off(\(Int(hOffRight))) > half(\(Int(hHalfRight))) > full(\(Int(hFullRight)))")

    // Minute: Off shifts closer to left edge than Half.
    check(mOff.digits.first!.x < mHalf.digits.first!.x,
          "minute digits shift closer to left edge in off (\(Int(mOff.digits.first!.x)) < \(Int(mHalf.digits.first!.x)))")

    // Report exact 12h vs 24h overlap with full dots at 348 so we can verify cleanly.
    let orbLeftEdge = hFull.orbCentres[0].x - DigitalWidgetLayout.orbRadius
    let h10Full = DigitalWidgetLayout.make(side: .hour, text: "10", dots: .full) { glyph($0).size.width }
    let h08Full = DigitalWidgetLayout.make(side: .hour, text: "08", dots: .full) { glyph($0).size.width }
    let overlap10 = (h10Full.digits.last!.x + h10Full.digits.last!.width) - orbLeftEdge
    let overlap08 = (h08Full.digits.last!.x + h08Full.digits.last!.width) - orbLeftEdge
    print(String(format: "info 12h '10' full-dot overlap: %.1f ref px (minX=%.1f); 24h '08' full-dot overlap: %.1f ref px (minX=%.1f)",
                 overlap10, h10Full.digits.first!.x, overlap08, h08Full.digits.first!.x))

    func checkBounds(side: DigitalWidgetSide, dots: DigitalDotsMode, texts: [String], label: String) {
        var worstMinX: CGFloat = .greatestFiniteMagnitude
        var worstMaxX: CGFloat = -.greatestFiniteMagnitude
        var worstMinY: CGFloat = .greatestFiniteMagnitude
        var worstMaxY: CGFloat = -.greatestFiniteMagnitude
        var worstText = ""
        for text in texts {
            let layout = DigitalWidgetLayout.make(side: side, text: text, dots: dots) { glyph($0).size.width }
            for placed in layout.digits {
                let g = glyph(placed.digit)
                let t = DigitalWidgetView.glyphTransform(for: placed.digit, path: g.path,
                                                         inkSize: g.size, placed: placed)
                let rect = Path(g.path).applying(t).boundingRect
                if rect.minX < worstMinX { worstMinX = rect.minX; worstText = text }
                if rect.maxX > worstMaxX { worstMaxX = rect.maxX }
                if rect.minY < worstMinY { worstMinY = rect.minY }
                if rect.maxY > worstMaxY { worstMaxY = rect.maxY }
            }
        }
        check(worstMinX >= 5 && worstMaxX <= design - 5,
              "\(label) [\(dots.rawValue)] horizontal bounds inside [5..\(Int(design - 5))] (got \(Int(worstMinX))..\(Int(worstMaxX)), widest \(worstText))")
        check(worstMinY >= 40 && worstMaxY <= design - 40,
              "\(label) [\(dots.rawValue)] vertical bounds inside [40..\(Int(design - 40))] (got \(Int(worstMinY))..\(Int(worstMaxY)))")
    }

    let hours12 = (1...12).map { String($0) }
    let hours24 = (0...23).map { String(format: "%02d", $0) }
    let minutes = (0...59).map { String(format: "%02d", $0) }
    for mode in [DigitalDotsMode.half, .full, .topDot, .off] {
        checkBounds(side: .hour, dots: mode, texts: hours12, label: "12-hour digits")
        checkBounds(side: .hour, dots: mode, texts: hours24, label: "24-hour digits")
    }
    for mode in [DigitalDotsMode.half, .bottomDot, .off] {
        checkBounds(side: .minute, dots: mode, texts: minutes, label: "all 60 minutes")
    }

    // ---- 2. Rendered pixel helpers ----
    func makeDate(hour: Int, minute: Int) -> Date {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 6; c.hour = hour; c.minute = minute
        return Calendar.current.date(from: c)!
    }

    func renderPixels(hour: Int, minute: Int, side: DigitalWidgetSide,
                      use24Hour: Bool = false, dots: DigitalDotsMode = .half,
                      color: DigitalClockColor = .coral,
                      appearance: WidgetAppearance = .black,
                      usesSystemGlass: Bool = false,
                      tileSide: CGFloat = 158, scale: CGFloat = 2) -> (w: Int, h: Int, rgba: [UInt8]) {
        let date = makeDate(hour: hour, minute: minute)
        let view = DigitalWidgetView(
            date: date, side: side, use24Hour: use24Hour, dots: dots,
            color: color, appearance: appearance, usesSystemGlass: usesSystemGlass
        )
        .background(usesSystemGlass ? Color.clear : appearance.background)
        .frame(width: tileSide, height: tileSide)
        .environment(\.colorScheme, appearance == .black ? .dark : .light)

        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = !usesSystemGlass
        guard let cg = renderer.cgImage else {
            print("FAIL could not render \(side) \(hour):\(minute)")
            exit(1)
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        let w = rep.pixelsWide, h = rep.pixelsHigh
        guard let ptr = rep.bitmapData else {
            print("FAIL missing bitmapData")
            exit(1)
        }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let dst = (y * w + x) * 4
                let src = y * rep.bytesPerRow + x * 4
                rgba[dst] = ptr[src]
                rgba[dst + 1] = ptr[src + 1]
                rgba[dst + 2] = ptr[src + 2]
                rgba[dst + 3] = ptr[src + 3]
            }
        }
        return (w, h, rgba)
    }

    func edgeDotBands(in img: (w: Int, h: Int, rgba: [UInt8]), x: Int, bg: (Int, Int, Int)) -> [Int] {
        var ys: [Int] = []
        for y in 0..<img.h {
            let i = (y * img.w + x) * 4
            let dr = abs(Int(img.rgba[i]) - bg.0)
            let dg = abs(Int(img.rgba[i + 1]) - bg.1)
            let db = abs(Int(img.rgba[i + 2]) - bg.2)
            if dr + dg + db > 60 { ys.append(y) }
        }
        return ys
    }

    // Half mode edge alignment (chord height is shorter than full diameter because center slice sits in gutter)
    let h12 = renderPixels(hour: 12, minute: 30, side: .hour, dots: .half)
    let m30 = renderPixels(hour: 12, minute: 30, side: .minute, dots: .half)
    let hRightEdge = edgeDotBands(in: h12, x: h12.w - 1, bg: (0, 0, 0))
    let mLeftEdge = edgeDotBands(in: m30, x: 0, bg: (0, 0, 0))
    check(hRightEdge.count > 50 && mLeftEdge.count > 50,
          "half mode: both edges carry outer dot arcs (H:\(hRightEdge.count), M:\(mLeftEdge.count))")
    if let hMin = hRightEdge.first, let hMax = hRightEdge.last,
       let mMin = mLeftEdge.first, let mMax = mLeftEdge.last {
        check(abs(hMin - mMin) <= 2 && abs(hMax - mMax) <= 2,
              "half mode: dot Y spans match (H:\(hMin)..\(hMax) vs M:\(mMin)..\(mMax))")
    }

    // Full mode on Hour + Off mode on Hour & Minute
    let h12Full = renderPixels(hour: 12, minute: 30, side: .hour, dots: .full)
    let h12Off = renderPixels(hour: 12, minute: 30, side: .hour, dots: .off)
    let m30Off = renderPixels(hour: 12, minute: 30, side: .minute, dots: .off)
    let orbColX = Int((hFull.orbCentres[0].x / design) * CGFloat(h12Full.w))
    check(edgeDotBands(in: h12Full, x: h12Full.w - 1, bg: (0, 0, 0)).isEmpty,
          "full mode: hour dots stay cleanly inside right edge")
    check(edgeDotBands(in: h12Full, x: orbColX, bg: (0, 0, 0)).count > 80,
          "full mode: hour draws both full dots inside tile")
    check(edgeDotBands(in: h12Off, x: h12Off.w - 1, bg: (0, 0, 0)).isEmpty &&
          edgeDotBands(in: m30Off, x: 0, bg: (0, 0, 0)).isEmpty,
          "off mode: neither hour nor minute draws edge dots")

    // Top Dot (Hour) & Bottom Dot (Minute) pixel checks
    let h8Top = renderPixels(hour: 8, minute: 17, side: .hour, dots: .topDot)
    let m17Bot = renderPixels(hour: 8, minute: 17, side: .minute, dots: .bottomDot)
    let hTopYs = edgeDotBands(in: h8Top, x: orbColX, bg: (0, 0, 0))
    let mBotColX = Int((mBot.orbCentres[0].x / design) * CGFloat(m17Bot.w))
    let mBotYs = edgeDotBands(in: m17Bot, x: mBotColX, bg: (0, 0, 0))
    check(hTopYs.count > 40 && hTopYs.allSatisfy { $0 < h8Top.h / 2 },
          "topDot mode: hour draws only top dot (y=\(hTopYs.first ?? 0)..\(hTopYs.last ?? 0))")
    check(mBotYs.count > 40 && mBotYs.allSatisfy { $0 > m17Bot.h / 2 },
          "bottomDot mode: minute draws only bottom dot (y=\(mBotYs.first ?? 0)..\(mBotYs.last ?? 0))")

    // White background contrast & Clear/Glass transparency
    for colour in [DigitalClockColor.coral, .monochrome] {
        let hw = renderPixels(hour: 12, minute: 30, side: .hour, dots: .half, color: colour, appearance: .white)
        check(edgeDotBands(in: hw, x: hw.w - 1, bg: (255, 255, 255)).count > 50,
              "white background + \(colour.rawValue) has visible split dots")
    }
    let glass = renderPixels(hour: 12, minute: 30, side: .hour, dots: .half, usesSystemGlass: true)
    check(glass.rgba[3] == 0, "clear/glass mode has transparent corners")

    // ---- 3. Contact sheet ----
    struct PairSpec {
        let label: String
        let hour: Int
        let minute: Int
        let use24Hour: Bool
        let hourDots: DigitalDotsMode
        let minuteDots: DigitalDotsMode
        let color: DigitalClockColor
        let appearance: WidgetAppearance
        let glass: Bool
    }

    let tileSide: CGFloat = 158
    let corner: CGFloat = tileSide * 0.22

    @ViewBuilder
    func tile(_ spec: PairSpec, side: DigitalWidgetSide) -> some View {
        let date = makeDate(hour: spec.hour, minute: spec.minute)
        let dots = side == .hour ? spec.hourDots : spec.minuteDots
        ZStack {
            if spec.glass {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color.white.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.32), lineWidth: 1)
                    )
            } else {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(spec.appearance.background)
            }
            DigitalWidgetView(
                date: date,
                side: side,
                use24Hour: spec.use24Hour,
                dots: dots,
                color: spec.color,
                appearance: spec.appearance,
                usesSystemGlass: spec.glass
            )
        }
        .frame(width: tileSide, height: tileSide)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .compositingGroup()
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }

    let rows: [[PairSpec]] = [
        [
            PairSpec(label: "12:30 · Half / Half", hour: 12, minute: 30, use24Hour: false, hourDots: .half, minuteDots: .half, color: .coral, appearance: .black, glass: false),
            PairSpec(label: "8:17 · Half Mono", hour: 8, minute: 17, use24Hour: false, hourDots: .half, minuteDots: .half, color: .monochrome, appearance: .black, glass: false),
            PairSpec(label: "08:58 · Half 24h", hour: 8, minute: 58, use24Hour: true, hourDots: .half, minuteDots: .half, color: .coral, appearance: .black, glass: false),
            PairSpec(label: "10:09 · Half Green", hour: 10, minute: 9, use24Hour: false, hourDots: .half, minuteDots: .half, color: .green, appearance: .black, glass: false),
        ],
        [
            PairSpec(label: "8:17 · Top / Bottom", hour: 8, minute: 17, use24Hour: false, hourDots: .topDot, minuteDots: .bottomDot, color: .monochrome, appearance: .black, glass: false),
            PairSpec(label: "12:30 · Top / Bottom", hour: 12, minute: 30, use24Hour: false, hourDots: .topDot, minuteDots: .bottomDot, color: .coral, appearance: .black, glass: false),
            PairSpec(label: "3:42 · Top / Bottom", hour: 3, minute: 42, use24Hour: false, hourDots: .topDot, minuteDots: .bottomDot, color: .blue, appearance: .black, glass: false),
            PairSpec(label: "08:58 · Top / Bottom", hour: 8, minute: 58, use24Hour: true, hourDots: .topDot, minuteDots: .bottomDot, color: .coral, appearance: .black, glass: false),
        ],
        [
            PairSpec(label: "12:30 · Full / Off", hour: 12, minute: 30, use24Hour: false, hourDots: .full, minuteDots: .off, color: .coral, appearance: .black, glass: false),
            PairSpec(label: "3:42 · Off / Off", hour: 3, minute: 42, use24Hour: false, hourDots: .off, minuteDots: .off, color: .purple, appearance: .black, glass: false),
            PairSpec(label: "12:30 · Top/Bot White", hour: 12, minute: 30, use24Hour: false, hourDots: .topDot, minuteDots: .bottomDot, color: .coral, appearance: .white, glass: false),
            PairSpec(label: "12:30 · Top/Bot Glass", hour: 12, minute: 30, use24Hour: false, hourDots: .topDot, minuteDots: .bottomDot, color: .coral, appearance: .black, glass: true),
        ],
    ]

    let sheet = VStack(alignment: .leading, spacing: 28) {
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            HStack(spacing: 34) {
                ForEach(Array(row.enumerated()), id: \.offset) { _, spec in
                    VStack(spacing: 10) {
                        HStack(spacing: 9) {
                            tile(spec, side: .hour)
                            tile(spec, side: .minute)
                        }
                        Text(spec.label)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                }
            }
        }
    }
    .padding(32)
    .background(
        LinearGradient(
            colors: [
                Color(red: 0.14, green: 0.16, blue: 0.22),
                Color(red: 0.22, green: 0.18, blue: 0.24),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    )
    .environment(\.colorScheme, .dark)

    let renderer = ImageRenderer(content: sheet)
    renderer.scale = 2
    if let cg = renderer.cgImage,
       let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
        let dest = "\(outDir)/digital-widget-pairs.png"
        try? data.write(to: URL(fileURLWithPath: dest))
        print("wrote \(dest) (\(cg.width)x\(cg.height))")
    } else {
        print("FAIL could not write contact sheet")
        failed += 1
    }

    if failed > 0 {
        print("FAILED \(failed)")
        exit(1)
    }
    print("all digital-widget checks passed")
}

MainActor.assumeIsolated { run() }
