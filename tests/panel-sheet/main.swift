import AppKit
import SwiftUI

// Renders the menu panel to a PNG for visual review. It uses a scratch preferences domain so a
// render never touches the user's settings, and a fixed date so the sheet is stable.

let suite = "com.theralls.hourring.panel-sheet"
let defaults = UserDefaults(suiteName: suite)!
defaults.removePersistentDomain(forName: suite)
defaults.set(false, forKey: "iconUse24Hour")
defaults.set(false, forKey: "menuUse24Hour")
defaults.set(false, forKey: "filledIcon")
defaults.set(false, forKey: "largeIcon")
defaults.set(false, forKey: "perDisplayIcons")
defaults.set(false, forKey: "redDot")
defaults.set("invert", forKey: "dotColor")
defaults.set(true, forKey: "roundedNumber")
defaults.set("bold", forKey: "numberWeight")
defaults.set("bar", forKey: "minuteHand")

let fixed = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 4,
                                                       hour: 15, minute: 42))!
let prefs = Preferences(defaults: defaults)

// The filled face with a coloured minute hand: the preview must show the colour through the
// template's cut-out, not a stroke on top of the disc.
let handSuite = suite + ".hand"
let handDefaults = UserDefaults(suiteName: handSuite)!
handDefaults.removePersistentDomain(forName: handSuite)
handDefaults.set(false, forKey: "iconUse24Hour")
handDefaults.set(false, forKey: "menuUse24Hour")
handDefaults.set(true, forKey: "filledIcon")
handDefaults.set(false, forKey: "largeIcon")
handDefaults.set(false, forKey: "perDisplayIcons")
handDefaults.set(false, forKey: "redDot")
handDefaults.set("0.98,0.36,0.30", forKey: "dotColor")
handDefaults.set(true, forKey: "roundedNumber")
handDefaults.set("bold", forKey: "numberWeight")
handDefaults.set("bar", forKey: "minuteHand")
let handPrefs = Preferences(defaults: handDefaults)

let noon = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 4,
                                                      hour: 12, minute: 30))!
let use24Hour = false

@MainActor
func render(prefs: Preferences, barIsDark: Bool, now: Date = fixed,
            tab: MenuPanelTab = .menuBar) -> NSImage? {
    let model = MenuPanelModel(prefs: prefs, onChange: {}, now: now)
    model.barIsDark = barIsDark
    model.refresh(now: now)
    let view = MenuPanelView(model: model, initialTab: tab)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    renderer.isOpaque = false
    return renderer.nsImage
}

let output = CommandLine.arguments.dropFirst().first ?? "/tmp"
let directory = URL(fileURLWithPath: output)

func write(_ image: NSImage?, _ name: String, maxHeight: CGFloat = 640) {
    guard let image,
          let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        print("FAIL could not render \(name)")
        exit(1)
    }
    let destination = directory.appendingPathComponent(name)
    do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: destination)
        print("wrote \(destination.path) (\(rep.pixelsWide)x\(rep.pixelsHigh))")
        let ptHeight = CGFloat(rep.pixelsHigh) / 2.0
        if ptHeight > maxHeight {
            print("FAIL \(name) height \(ptHeight) pt exceeds \(Int(maxHeight)) pt budget")
            exit(1)
        }
        if let cornerAlpha = rep.colorAt(x: 0, y: 0)?.alphaComponent, cornerAlpha > 0.001 {
            print("FAIL \(name) top-left corner is not transparent (alpha=\(cornerAlpha)) — would cause rectangular window border")
            exit(1)
        }
    } catch {
        print("FAIL write \(destination.path): \(error)")
        exit(1)
    }
}

write(MainActor.assumeIsolated { render(prefs: prefs, barIsDark: false) }, "menu-panel.png")
write(MainActor.assumeIsolated { render(prefs: prefs, barIsDark: true) }, "menu-panel-dark.png")
// The layout the hero was cut from, to review the exact copy inside the panel.
write(MainActor.assumeIsolated { render(prefs: prefs, barIsDark: false, now: noon) }, "menu-panel-noon.png")
// Filled face + a coloured minute hand, light and dark bars.
write(MainActor.assumeIsolated { render(prefs: handPrefs, barIsDark: false) },
      "menu-panel-colour-hand.png")
write(MainActor.assumeIsolated { render(prefs: handPrefs, barIsDark: true) },
      "menu-panel-colour-hand-dark.png")
// Display tab with Window Margin + Display Frame + Rounded Bottom Corners enabled.
let displaySuite = suite + ".display"
let displayDefaults = UserDefaults(suiteName: displaySuite)!
displayDefaults.removePersistentDomain(forName: displaySuite)
displayDefaults.set(true, forKey: "windowMarginGuard")
displayDefaults.set(true, forKey: "windowMarginFrame")
displayDefaults.set(true, forKey: "roundedBottomCorners")
displayDefaults.set(true, forKey: "filledIcon")
displayDefaults.set(true, forKey: "roundedNumber")
displayDefaults.set(true, forKey: "perDisplayIcons")
let displayPrefs = Preferences(defaults: displayDefaults)
write(MainActor.assumeIsolated { render(prefs: displayPrefs, barIsDark: true, now: noon, tab: .display) },
      "menu-panel-display-tab.png")
// Menu Bar tab with Per-display icons + Click opens Notification Center enabled.
let ncSuite = suite + ".nc"
let ncDefaults = UserDefaults(suiteName: ncSuite)!
ncDefaults.removePersistentDomain(forName: ncSuite)
ncDefaults.set(false, forKey: "iconUse24Hour")
ncDefaults.set(false, forKey: "menuUse24Hour")
ncDefaults.set(true, forKey: "filledIcon")
ncDefaults.set(true, forKey: "roundedNumber")
ncDefaults.set("medium", forKey: "numberWeight")
ncDefaults.set(true, forKey: "perDisplayIcons")
ncDefaults.set(true, forKey: "clickOpensNotificationCenter")
let ncPrefs = Preferences(defaults: ncDefaults)
write(MainActor.assumeIsolated { render(prefs: ncPrefs, barIsDark: true, now: noon, tab: .menuBar) },
      "menu-panel-nc-expanded.png",
      maxHeight: MenuPanelLayout.maxHeight)
