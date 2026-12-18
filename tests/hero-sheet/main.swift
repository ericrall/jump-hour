import AppKit
import SwiftUI

// Renders the hero clock at the reference's size. With no arguments it writes the review sheet;
// with an output path and a JSON tuning file it renders one candidate for the fitting loop.

let args = Array(CommandLine.arguments.dropFirst())

@MainActor
func render(_ tuning: MenuHeroClock.Tuning, hour: String = "12", minute: String = "30") -> NSImage? {
    let view = MenuHeroClock(hour: hour, minute: minute, meridiem: nil, tuning: tuning)
        .frame(width: 600, height: 272)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 1
    renderer.isOpaque = true
    return renderer.nsImage
}

func write(_ image: NSImage?, _ url: URL) {
    guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        print("FAIL render \(url.lastPathComponent)"); exit(1)
    }
    do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try png.write(to: url)
    } catch { print("FAIL write \(url.path): \(error)"); exit(1) }
}

func parseTuning(from path: String) -> MenuHeroClock.Tuning {
    var tuning = MenuHeroClock.Tuning()
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return tuning
    }
    func number(_ key: String, _ fallback: CGFloat) -> CGFloat {
        CGFloat((object[key] as? NSNumber)?.doubleValue ?? Double(fallback))
    }
    tuning.offsetX = number("offsetX", tuning.offsetX)
    tuning.offsetY = number("offsetY", tuning.offsetY)
    tuning.scale = number("scale", tuning.scale)
    tuning.tracking = number("tracking", tuning.tracking)
    tuning.colonGap = number("colonGap", tuning.colonGap)
    tuning.stroke = number("stroke", tuning.stroke)
    tuning.orbRadius = number("orbRadius", tuning.orbRadius)
    tuning.orb2Radius = number("orb2Radius", tuning.orb2Radius)
    tuning.orbCore = number("orbCore", tuning.orbCore)
    tuning.orbMid = number("orbMid", tuning.orbMid)
    tuning.orbRim = number("orbRim", tuning.orbRim)
    tuning.orbInner = number("orbInner", tuning.orbInner)
    tuning.fontScale = number("fontScale", tuning.fontScale)
    tuning.fontBlack = number("fontBlack", tuning.fontBlack)
    tuning.widthScale = number("widthScale", tuning.widthScale)
    tuning.joinWidth = number("joinWidth", tuning.joinWidth)
    tuning.joinSoftness = number("joinSoftness", tuning.joinSoftness)
    tuning.rimWidth = number("rimWidth", tuning.rimWidth)
    tuning.rimAlpha = number("rimAlpha", tuning.rimAlpha)
    tuning.rimBlur = number("rimBlur", tuning.rimBlur)
    tuning.blur = number("blur", tuning.blur)
    tuning.joinAlpha = number("joinAlpha", tuning.joinAlpha)
    tuning.joinBands = number("joinBands", tuning.joinBands)
    tuning.joinProfile = number("joinProfile", tuning.joinProfile)
    tuning.joinMode = number("joinMode", tuning.joinMode)
    tuning.glowWidth = number("glowWidth", tuning.glowWidth)
    tuning.glowAlpha = number("glowAlpha", tuning.glowAlpha)
    tuning.glowSteps = number("glowSteps", tuning.glowSteps)
    tuning.highlightDX = number("highlightDX", tuning.highlightDX)
    tuning.highlightDY = number("highlightDY", tuning.highlightDY)
    tuning.highlightAlpha = number("highlightAlpha", tuning.highlightAlpha)
    tuning.highlightRadius = number("highlightRadius", tuning.highlightRadius)
    for slot in 0..<4 {
        if let tilt = (object["p\(slot)t"] as? NSNumber)?.doubleValue,
           slot < tuning.positionTilts.count {
            tuning.positionTilts[slot] = CGFloat(tilt)
        }
        let x = (object["p\(slot)x"] as? NSNumber)?.doubleValue
        let y = (object["p\(slot)y"] as? NSNumber)?.doubleValue
        if (x != nil || y != nil), slot < tuning.positionOffsets.count {
            tuning.positionOffsets[slot] = CGPoint(x: x ?? tuning.positionOffsets[slot].x,
                                                   y: y ?? tuning.positionOffsets[slot].y)
        }
    }
    tuning.orbOffset1 = CGPoint(x: number("orb1DX", tuning.orbOffset1.x), y: number("orb1DY", tuning.orbOffset1.y))
    tuning.orbOffset2 = CGPoint(x: number("orb2DX", tuning.orbOffset2.x), y: number("orb2DY", tuning.orbOffset2.y))
    return tuning
}

if args.count == 2 {
    let destination = URL(fileURLWithPath: args[0])
    let candidate = parseTuning(from: args[1])
    write(MainActor.assumeIsolated { render(candidate) }, destination)
    exit(0)
}

let directory = URL(fileURLWithPath: args.first ?? "/tmp")
write(MainActor.assumeIsolated { render(.init()) },
      directory.appendingPathComponent("menu-hero.png"))
write(MainActor.assumeIsolated { render(.init(), hour: "11", minute: "42") },
      directory.appendingPathComponent("menu-hero-1142.png"))
print("wrote the hero sheet to \(directory.path)")
