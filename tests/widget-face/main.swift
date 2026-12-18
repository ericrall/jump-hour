import SwiftUI
import AppKit

// Renders the widget's face offscreen so it can be reviewed without adding the widget
// to the desktop. Not a widget test — a visual check of the SwiftUI face.

@MainActor
func run() {
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/sheets"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let fixed = Date(timeIntervalSince1970: 1_700_000_000)   // Tue Nov 14 2023, 22:13 local

func render(side: CGFloat, scale: CGFloat, appearance: WidgetAppearance,
            handStyle: HandStyle = .tapered, shape: FaceShape = .square,
            ringText: String? = nil, numeralDesign: NumeralDesign = .standard,
            minute: Int = 13, name: String) {
    let date = fixed.addingTimeInterval(TimeInterval((minute - 13) * 60))
    let content = ZStack {
        if shape == .circle {
            // A dark lock screen: .primary resolves to the vibrant white ink there.
            Circle().fill(Color.black).environment(\.colorScheme, .dark)
            HourRingWidgetView(date: date, use24Hour: true, appearance: appearance,
                               handStyle: handStyle, shape: .circle, inkOverride: .primary,
                               ringText: ringText)
        } else {
            RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                .fill(appearance.background)
            HourRingWidgetView(date: date, use24Hour: true, appearance: appearance, handStyle: handStyle,
                               numeralDesign: numeralDesign, ringText: ringText)
        }
    }
    .frame(width: side, height: side)
    .clipShape(shape == .circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)))
    .environment(\.colorScheme, shape == .circle ? .dark : .light)

    let renderer = ImageRenderer(content: content)
    renderer.scale = scale
    guard let image = renderer.cgImage else {
        print("FAIL could not render \(name)")
        exit(1)
    }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        print("FAIL could not encode \(name)")
        exit(1)
    }
    let path = "\(outDir)/\(name)"
    try? data.write(to: URL(fileURLWithPath: path))
    print("wrote \(path) (\(image.width)x\(image.height))")
}

var failed = 0
func check(_ condition: Bool, _ name: String) {
    if condition { print("ok   \(name)") } else { print("FAIL \(name)"); failed += 1 }
}

/// Renders a face and returns its pixels (white ink on black).
func pixels(minute: Int, ringText: String?, circle: Bool = false,
            handStyle: HandStyle = .tapered) -> (w: Int, h: Int, data: [UInt8]) {
    var comps = DateComponents()
    comps.year = 2026; comps.month = 11; comps.day = 30; comps.hour = 14; comps.minute = minute
    let date = Calendar.current.date(from: comps)!
    let side: CGFloat = 316
    let content = ZStack {
        Color.black
        HourRingWidgetView(date: date, use24Hour: true, appearance: .black,
                           handStyle: handStyle,
                           shape: circle ? .circle : .square,
                           inkOverride: circle ? .primary : nil,
                           ringText: ringText)
    }.frame(width: side, height: side)
    .environment(\.colorScheme, circle ? .dark : .light)
    let renderer = ImageRenderer(content: content)
    renderer.scale = 1
    guard let cg = renderer.cgImage else { print("FAIL render"); exit(1) }
    let rep = NSBitmapImageRep(cgImage: cg)
    let w = rep.pixelsWide, h = rep.pixelsHigh
    guard let ptr = rep.bitmapData else { print("FAIL pixels"); exit(1) }
    var data = [UInt8](repeating: 0, count: w * h * 4)
    for y in 0..<h {
        for x in 0..<w {
            let i = (y * w + x) * 4
            data[i] = ptr[y * rep.bytesPerRow + x * 4]
            data[i + 1] = ptr[y * rep.bytesPerRow + x * 4 + 1]
            data[i + 2] = ptr[y * rep.bytesPerRow + x * 4 + 2]
            data[i + 3] = ptr[y * rep.bytesPerRow + x * 4 + 3]
        }
    }
    return (w, h, data)
}

/// The ring text's ink: pixels present with it that are absent without it.
func greetingInk(minute: Int, ringText: String, circle: Bool = false) -> (x: Double, y: Double, count: Int) {
    let with = pixels(minute: minute, ringText: ringText, circle: circle)
    let without = pixels(minute: minute, ringText: nil, circle: circle)
    var sx = 0.0, sy = 0.0, n = 0
    for y in 0..<with.h {
        for x in 0..<with.w {
            let i = (y * with.w + x) * 4
            let a = Int(with.data[i]) + Int(with.data[i + 1]) + Int(with.data[i + 2])
            let b = Int(without.data[i]) + Int(without.data[i + 1]) + Int(without.data[i + 2])
            if a > b + 30 {
                sx += Double(x); sy += Double(y); n += 1
            }
        }
    }
    return (n == 0 ? 0 : sx / Double(n), n == 0 ? 0 : sy / Double(n), n)
}

let bottom = greetingInk(minute: 0, ringText: "forty-one")
check(bottom.count > 200, "the greeting draws ink")
check(bottom.y > 170, "with the hand up, the greeting sits below the dial's centre")
let top = greetingInk(minute: 30, ringText: "forty-one")
check(top.y < 146, "with the hand down, the greeting sits above the dial's centre")
let left = greetingInk(minute: 15, ringText: "forty-one")
check(left.x < 130, "with the hand right, the greeting sits on the left")
let right = greetingInk(minute: 45, ringText: "forty-one")
check(right.x > 186, "with the hand left, the greeting sits on the right")

/// How far around the dial the greeting's ink reaches, in degrees.
func greetingSweep(minute: Int, ringText: String) -> Double {
    let with = pixels(minute: minute, ringText: ringText)
    let without = pixels(minute: minute, ringText: nil)
    var angles: [Double] = []
    for y in 0..<with.h {
        for x in 0..<with.w {
            let i = (y * with.w + x) * 4
            let a = Int(with.data[i]) + Int(with.data[i + 1]) + Int(with.data[i + 2])
            let b = Int(without.data[i]) + Int(without.data[i + 1]) + Int(without.data[i + 2])
            if a > b + 40 {
                let dx = Double(x) - Double(with.w) / 2
                let dy = Double(with.h) / 2 - Double(y)
                angles.append(atan2(dx, dy) * 180 / .pi)
            }
        }
    }
    guard angles.count > 20 else { return 0 }
    let normalized = angles.map { ($0 + 360).truncatingRemainder(dividingBy: 360) }.sorted()
    var gap = 0.0
    for i in 0..<normalized.count {
        let next = i + 1 < normalized.count ? normalized[i + 1] : normalized[0] + 360
        gap = max(gap, next - normalized[i])
    }
    return 360 - gap
}
// The ring now carries the minute in words ("fifteen") rather than a greeting sentence, so it
// is a word, not a half-sentence: it must still wrap with the dial and never collapse to a line.
for minute in [0, 15, 30, 45] {
    let sweep = greetingSweep(minute: minute, ringText: "forty-one")
    check(sweep >= 45 && sweep <= 200,
          "the minute in words wraps the dial at \(minute) minutes (got \(Int(sweep)) degrees)")
}
check(greetingSweep(minute: 0, ringText: "forty-one") > 40, "an empty ring text draws nothing")
if greetingSweep(minute: 0, ringText: "") != 0 { failed += 1; print("FAIL empty ring text drew ink") }

// The lock-screen face must not gain the greeting.
check(greetingInk(minute: 0, ringText: "forty-one", circle: true).count == 0,
      "the lock-screen circle is untouched by the greeting")

// Words-only minute hand: words are locked on (even with nil/empty ringText), centered AT the
// minute angle (not opposite), and no separate hand/dot/dash is drawn on the opposite side.
func outerRingCentroid(minute: Int, handStyle: HandStyle, ringText: String?) -> (x: Double, y: Double, count: Int) {
    let img = pixels(minute: minute, ringText: ringText, handStyle: handStyle)
    let cx = Double(img.w) / 2.0, cy = Double(img.h) / 2.0
    var sx = 0.0, sy = 0.0, n = 0
    for y in 0..<img.h {
        for x in 0..<img.w {
            let dist = hypot(Double(x) - cx, Double(y) - cy)
            // Sample strictly in the ring-slot band outside the central hour numeral.
            guard dist >= Double(img.w) * 0.32 else { continue }
            let i = (y * img.w + x) * 4
            let lum = Int(img.data[i]) + Int(img.data[i + 1]) + Int(img.data[i + 2])
            if lum > 80 {
                sx += Double(x); sy += Double(y); n += 1
            }
        }
    }
    return (n == 0 ? 0 : sx / Double(n), n == 0 ? 0 : sy / Double(n), n)
}

let wordsTop = outerRingCentroid(minute: 0, handStyle: .words, ringText: nil)
check(wordsTop.count > 200, "words hand draws minute words even when ringText is nil")
check(wordsTop.y < 100, "words hand at :00 centers 'o'clock' at 12 o'clock (top), got y=\(Int(wordsTop.y))")

let wordsRight = outerRingCentroid(minute: 15, handStyle: .words, ringText: "")
check(wordsRight.count > 200, "words hand draws minute words even when ringText is empty")
check(wordsRight.x > 216, "words hand at :15 centers 'fifteen' at 3 o'clock (right), got x=\(Int(wordsRight.x))")

let wordsBottom = outerRingCentroid(minute: 30, handStyle: .words, ringText: nil)
check(wordsBottom.y > 216, "words hand at :30 centers 'thirty' at 6 o'clock (bottom), got y=\(Int(wordsBottom.y))")

let wordsLeft = outerRingCentroid(minute: 45, handStyle: .words, ringText: nil)
check(wordsLeft.x < 100, "words hand at :45 centers 'forty-five' at 9 o'clock (left), got x=\(Int(wordsLeft.x))")

// Verify no separate dot/dash/hand ink appears opposite the minute angle in .words mode.
do {
    let img = pixels(minute: 0, ringText: nil, handStyle: .words)
    var bottomInk = 0
    for y in Int(Double(img.h) * 0.72)..<img.h {
        for x in 0..<img.w {
            let i = (y * img.w + x) * 4
            if Int(img.data[i]) + Int(img.data[i + 1]) + Int(img.data[i + 2]) > 80 {
                bottomInk += 1
            }
        }
    }
    check(bottomInk == 0, "words hand at :00 draws zero ink on the opposite (6 o'clock) side")
}

// Contact sheet for visual review of .words at cardinal + diagonal minutes.
render(side: 158, scale: 2, appearance: .black, handStyle: .words, numeralDesign: .rounded, minute: 0, name: "widget-face-words-hand-00.png")
render(side: 158, scale: 2, appearance: .black, handStyle: .words, numeralDesign: .rounded, minute: 15, name: "widget-face-words-hand-15.png")
render(side: 158, scale: 2, appearance: .black, handStyle: .words, numeralDesign: .rounded, minute: 23, name: "widget-face-words-hand-23.png")
render(side: 158, scale: 2, appearance: .black, handStyle: .words, numeralDesign: .rounded, minute: 30, name: "widget-face-words-hand-30.png")
render(side: 158, scale: 2, appearance: .black, handStyle: .words, numeralDesign: .rounded, minute: 45, name: "widget-face-words-hand-45.png")
render(side: 158, scale: 2, appearance: .white, handStyle: .words, numeralDesign: .rounded, minute: 52, name: "widget-face-words-hand-52-white.png")

render(side: 158, scale: 2, appearance: .black, ringText: "forty-one", name: "widget-face-greeting.png")
render(side: 158, scale: 2, appearance: .black, ringText: "eleven forty-nine", name: "widget-face-words.png")
render(side: 158, scale: 2, appearance: .white, ringText: "Guten Morgen, Eric.", name: "widget-face-greeting-white.png")

render(side: 158, scale: 2, appearance: .white, name: "widget-face-white.png")
render(side: 158, scale: 2, appearance: .white, handStyle: .bar, name: "widget-face-bar.png")
render(side: 158, scale: 2, appearance: .white, handStyle: .softTaper, name: "widget-face-soft.png")
render(side: 158, scale: 2, appearance: .black, handStyle: .dot, name: "widget-face-dot.png")
render(side: 158, scale: 2, appearance: .black, handStyle: .dot, minute: 23, name: "widget-face-dot-corner.png")
render(side: 158, scale: 2, appearance: .black, handStyle: .dot, ringText: "twenty-three", minute: 23, name: "widget-face-dot-words.png")
render(side: 158, scale: 2, appearance: .black, ringText: "forty-one", numeralDesign: .rounded, name: "widget-face-rounded.png")
render(side: 158, scale: 2, appearance: .black, handStyle: .dash, name: "widget-face-dash.png")
render(side: 158, scale: 2, appearance: .black, handStyle: .softTaper, ringText: "forty-one", name: "widget-face-soft-greeting.png")
render(side: 72, scale: 3, appearance: .black, shape: .circle, name: "widget-face-accessory.png")
}

MainActor.assumeIsolated { run() }
