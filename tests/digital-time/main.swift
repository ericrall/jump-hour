import AppKit
import SwiftUI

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

    var glyphCache: [Character: (path: CGPath, size: CGSize)] = [:]
    func glyph(_ ch: Character) -> (path: CGPath, size: CGSize) {
        if let hit = glyphCache[ch] { return hit }
        let g = HeroFont.glyph(ch, fontScale: DigitalWidgetLayout.fontScale,
                               widthScale: DigitalWidgetLayout.widthScale)!
        glyphCache[ch] = g
        return g
    }

    // ---- 1. Horizontal layout exhaustive bounds ----
    let sampleMinutes = ["00", "08", "17", "30", "42", "58"]
    let hours12 = (1...12).map { String($0) }
    let hours24 = (0...23).map { String(format: "%02d", $0) }

    func verifyHorizontal(_ hours: [String], label: String) {
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        var worst = ""
        var design = CGSize.zero
        for h in hours {
            for m in sampleMinutes {
                let layout = DigitalTimeLayout.makeHorizontal(hour: h, minute: m) { glyph($0).size.width }
                design = layout.designSize
                if layout.orbCentres.count != 2 {
                    check(false, "\(label) \(h):\(m) orb count == 2")
                }
                for placed in layout.digits {
                    let g = glyph(placed.digit)
                    let t = DigitalTimeView.glyphTransform(for: placed, path: g.path, inkSize: g.size)
                    let r = Path(g.path).applying(t).boundingRect
                    if r.minX < minX { minX = r.minX; worst = "\(h):\(m)" }
                    if r.maxX > maxX { maxX = r.maxX; worst = "\(h):\(m)" }
                    if r.minY < minY { minY = r.minY }
                    if r.maxY > maxY { maxY = r.maxY }
                }
            }
        }
        check(minX >= 4 && maxX <= design.width - 4,
              "horizontal \(label) X inside [4..\(Int(design.width - 4))] (got \(Int(minX))..\(Int(maxX)), worst \(worst))")
        check(minY >= 16 && maxY <= design.height - 16,
              "horizontal \(label) Y inside [16..\(Int(design.height - 16))] (got \(Int(minY))..\(Int(maxY)))")
    }

    verifyHorizontal(hours12, label: "12h")
    verifyHorizontal(hours24, label: "24h")

    let sampleH = DigitalTimeLayout.makeHorizontal(hour: "12", minute: "30") { glyph($0).size.width }
    check(sampleH.digits.count == 4, "horizontal 12:30 places 4 digits")
    check(sampleH.digits[0].joinPartnerIndex == nil && sampleH.digits[1].joinPartnerIndex == 0,
          "horizontal hour digits share overlap join")
    check(sampleH.digits[2].joinPartnerIndex == nil && sampleH.digits[3].joinPartnerIndex == 2,
          "horizontal minute digits share overlap join")
    check(sampleH.orbCentres.count == 2 && sampleH.orbCentres[0].y < sampleH.orbCentres[1].y,
          "horizontal places upper and lower colon pearls")

    let singleH = DigitalTimeLayout.makeHorizontal(hour: "9", minute: "41") { glyph($0).size.width }
    check(singleH.digits.count == 3, "horizontal 9:41 places 3 digits")
    check(singleH.digits[0].slot == 1 && singleH.digits[1].slot == 2 && singleH.digits[2].slot == 3,
          "single-digit hour keeps slot tilts aligned (1, 2, 3)")

    // ---- 2. Stacked layout exhaustive bounds + row separation ----
    func verifyStacked(_ hours: [String], label: String) {
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        var minRowGap = CGFloat.greatestFiniteMagnitude
        var worstGapTime = ""
        var design = CGSize.zero

        for h in hours {
            for m in sampleMinutes {
                let layout = DigitalTimeLayout.makeStacked(hour: h, minute: m) { glyph($0).size.width }
                design = layout.designSize
                if !layout.orbCentres.isEmpty {
                    check(false, "stacked \(h):\(m) must have no colon orbs")
                }
                var hourMaxY = -CGFloat.greatestFiniteMagnitude
                var minuteMinY = CGFloat.greatestFiniteMagnitude
                let hCount = h.count
                for (i, placed) in layout.digits.enumerated() {
                    let g = glyph(placed.digit)
                    let t = DigitalTimeView.glyphTransform(for: placed, path: g.path, inkSize: g.size)
                    let r = Path(g.path).applying(t).boundingRect
                    minX = min(minX, r.minX)
                    maxX = max(maxX, r.maxX)
                    minY = min(minY, r.minY)
                    maxY = max(maxY, r.maxY)
                    if i < hCount {
                        hourMaxY = max(hourMaxY, r.maxY)
                    } else {
                        minuteMinY = min(minuteMinY, r.minY)
                    }
                }
                let gap = minuteMinY - hourMaxY
                if gap < minRowGap {
                    minRowGap = gap
                    worstGapTime = "\(h):\(m)"
                }
            }
        }
        check(minX >= 40 && maxX <= design.width - 40,
              "stacked \(label) X inside [40..\(Int(design.width - 40))] (got \(Int(minX))..\(Int(maxX)))")
        check(minY >= 8 && maxY <= design.height - 8,
              "stacked \(label) Y inside [8..\(Int(design.height - 8))] (got \(Int(minY))..\(Int(maxY)))")
        check(minRowGap >= 0,
              "stacked \(label) rows do not collide (min gap \(String(format: "%.1f", minRowGap)) ref px at \(worstGapTime))")
    }

    verifyStacked(hours12, label: "12h")
    verifyStacked(hours24, label: "24h")

    // ---- 3. Rendered pixel assertions ----
    func makeDate(hour: Int, minute: Int) -> Date {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 15; c.hour = hour; c.minute = minute
        return Calendar.current.date(from: c)!
    }

    func render(hour: Int, minute: Int, use24Hour: Bool = false,
                layoutMode: DigitalSmallLayout, color: DigitalClockColor = .coral,
                appearance: WidgetAppearance = .black, glass: Bool = false,
                size: CGSize) -> (w: Int, h: Int, rgba: [UInt8]) {
        let view = DigitalTimeView(
            date: makeDate(hour: hour, minute: minute),
            use24Hour: use24Hour,
            layoutMode: layoutMode,
            color: color,
            appearance: appearance,
            usesSystemGlass: glass
        )
        .background(glass ? Color.clear : appearance.background)
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, appearance == .black ? .dark : .light)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        renderer.isOpaque = !glass
        guard let cg = renderer.cgImage else {
            print("FAIL could not render \(layoutMode) \(hour):\(minute)")
            exit(1)
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        let w = rep.pixelsWide, h = rep.pixelsHigh
        let ptr = rep.bitmapData!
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

    func nonBgCount(_ img: (w: Int, h: Int, rgba: [UInt8]), bg: (Int, Int, Int)) -> Int {
        var count = 0
        for i in stride(from: 0, to: img.rgba.count, by: 4) {
            let dr = abs(Int(img.rgba[i]) - bg.0)
            let dg = abs(Int(img.rgba[i + 1]) - bg.1)
            let db = abs(Int(img.rgba[i + 2]) - bg.2)
            if dr + dg + db > 50 { count += 1 }
        }
        return count
    }

    let smallStacked = render(hour: 12, minute: 30, layoutMode: .stacked, size: CGSize(width: 158, height: 158))
    let smallHoriz = render(hour: 12, minute: 30, layoutMode: .horizontal, size: CGSize(width: 158, height: 158))
    let mediumHoriz = render(hour: 12, minute: 30, layoutMode: .horizontal, size: CGSize(width: 338, height: 158))
    let mediumWhite = render(hour: 9, minute: 41, layoutMode: .horizontal, appearance: .white, size: CGSize(width: 338, height: 158))
    let smallGlass = render(hour: 11, minute: 11, layoutMode: .stacked, glass: true, size: CGSize(width: 158, height: 158))

    let stackedInk = nonBgCount(smallStacked, bg: (0, 0, 0))
    let horizInk = nonBgCount(smallHoriz, bg: (0, 0, 0))
    let medInk = nonBgCount(mediumHoriz, bg: (0, 0, 0))
    let medWhiteInk = nonBgCount(mediumWhite, bg: (255, 255, 255))

    check(stackedInk > Int(Double(horizInk) * 1.65),
          "small stacked carries >1.65x ink area of small horizontal (\(stackedInk) vs \(horizInk))")
    check(medInk > 30000, "medium horizontal renders rich hero numerals (\(medInk) ink px)")
    check(medWhiteInk > 20000, "medium white plate renders crisp contrast (\(medWhiteInk) ink px)")
    check(smallGlass.rgba[3] == 0, "clear/glass mode keeps corners transparent")

    // ---- 4. Visual Contact Sheet ----
    struct TileSpec {
        let label: String
        let hour: Int
        let minute: Int
        let use24Hour: Bool
        let layout: DigitalSmallLayout
        let color: DigitalClockColor
        let appearance: WidgetAppearance
        let glass: Bool
        let size: CGSize
    }

    let smallSize = CGSize(width: 158, height: 158)
    let medSize = CGSize(width: 338, height: 158)

    @ViewBuilder
    func card(_ spec: TileSpec) -> some View {
        let corner: CGFloat = 158 * 0.22
        VStack(spacing: 8) {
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
                DigitalTimeView(
                    date: makeDate(hour: spec.hour, minute: spec.minute),
                    use24Hour: spec.use24Hour,
                    layoutMode: spec.layout,
                    color: spec.color,
                    appearance: spec.appearance,
                    usesSystemGlass: spec.glass
                )
            }
            .frame(width: spec.size.width, height: spec.size.height)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .compositingGroup()
            .shadow(color: .black.opacity(0.35), radius: 10, y: 4)

            Text(spec.label)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.84))
        }
    }

    let rowStacked: [TileSpec] = [
        .init(label: "Small Stacked · 12:30", hour: 12, minute: 30, use24Hour: false, layout: .stacked, color: .coral, appearance: .black, glass: false, size: smallSize),
        .init(label: "Small Stacked · 9:41", hour: 9, minute: 41, use24Hour: false, layout: .stacked, color: .monochrome, appearance: .black, glass: false, size: smallSize),
        .init(label: "Small Stacked · 08:58", hour: 8, minute: 58, use24Hour: true, layout: .stacked, color: .blue, appearance: .black, glass: false, size: smallSize),
        .init(label: "Small Stacked · White", hour: 3, minute: 42, use24Hour: false, layout: .stacked, color: .coral, appearance: .white, glass: false, size: smallSize),
        .init(label: "Small Stacked · Glass", hour: 11, minute: 11, use24Hour: false, layout: .stacked, color: .coral, appearance: .black, glass: true, size: smallSize),
    ]

    let rowSmallHoriz: [TileSpec] = [
        .init(label: "Small Horiz · 12:30", hour: 12, minute: 30, use24Hour: false, layout: .horizontal, color: .coral, appearance: .black, glass: false, size: smallSize),
        .init(label: "Small Horiz · 9:41", hour: 9, minute: 41, use24Hour: false, layout: .horizontal, color: .monochrome, appearance: .black, glass: false, size: smallSize),
        .init(label: "Small Horiz · 08:58", hour: 8, minute: 58, use24Hour: true, layout: .horizontal, color: .green, appearance: .black, glass: false, size: smallSize),
        .init(label: "Small Horiz · White", hour: 3, minute: 42, use24Hour: false, layout: .horizontal, color: .coral, appearance: .white, glass: false, size: smallSize),
        .init(label: "Small Horiz · Glass", hour: 11, minute: 11, use24Hour: false, layout: .horizontal, color: .coral, appearance: .black, glass: true, size: smallSize),
    ]

    let rowMedTop: [TileSpec] = [
        .init(label: "Medium · 12:30 Coral Black", hour: 12, minute: 30, use24Hour: false, layout: .horizontal, color: .coral, appearance: .black, glass: false, size: medSize),
        .init(label: "Medium · 08:58 24h Blue", hour: 8, minute: 58, use24Hour: true, layout: .horizontal, color: .blue, appearance: .black, glass: false, size: medSize),
    ]

    let rowMedBot: [TileSpec] = [
        .init(label: "Medium · 9:41 Coral White", hour: 9, minute: 41, use24Hour: false, layout: .horizontal, color: .coral, appearance: .white, glass: false, size: medSize),
        .init(label: "Medium · 11:11 Clear Glass", hour: 11, minute: 11, use24Hour: false, layout: .horizontal, color: .monochrome, appearance: .black, glass: true, size: medSize),
    ]

    let sheet = VStack(alignment: .leading, spacing: 26) {
        HStack(spacing: 22) {
            ForEach(Array(rowStacked.enumerated()), id: \.offset) { _, spec in card(spec) }
        }
        HStack(spacing: 22) {
            ForEach(Array(rowSmallHoriz.enumerated()), id: \.offset) { _, spec in card(spec) }
        }
        HStack(spacing: 28) {
            ForEach(Array(rowMedTop.enumerated()), id: \.offset) { _, spec in card(spec) }
        }
        HStack(spacing: 28) {
            ForEach(Array(rowMedBot.enumerated()), id: \.offset) { _, spec in card(spec) }
        }
    }
    .padding(30)
    .background(
        LinearGradient(
            colors: [
                Color(red: 0.12, green: 0.14, blue: 0.20),
                Color(red: 0.20, green: 0.16, blue: 0.22),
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
        let dest = "\(outDir)/digital-time-sheet.png"
        try? data.write(to: URL(fileURLWithPath: dest))
        print("wrote \(dest) (\(cg.width)x\(cg.height))")
    } else {
        print("FAIL could not write digital-time contact sheet")
        failed += 1
    }

    if failed > 0 {
        print("FAILED \(failed)")
        exit(1)
    }
    print("all digital-time checks passed")
}

MainActor.assumeIsolated { run() }
