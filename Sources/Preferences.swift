import AppKit

/// UserDefaults-backed settings. Nothing else owns app state.
/// How the status item is drawn. The system tints template art for the bar, which turns it white on
/// a bar macOS treats as dark; the other two options paint the icon ourselves.
enum MenuBarIconStyle: String, CaseIterable, Sendable {
    /// Whatever the bar asks for — the system's monochrome treatment.
    case tint
    /// Always black, so the icon reads as black on any bar.
    case black
    /// The app's own colour, adjusted for contrast against the bar.
    case colour

    var title: String {
        switch self {
        case .tint: return "Tint"
        case .black: return "Black"
        case .colour: return "Colour"
        }
    }
}

final class Preferences {
    enum Key {
        static let use24Hour = "use24Hour"          // legacy: the single switch, migrated below
        static let iconUse24Hour = "iconUse24Hour"
        static let menuUse24Hour = "menuUse24Hour"
        static let redDot = "redDot"
        static let dotColor = "dotColor"
        static let roundedNumber = "roundedNumber"
        static let numberWeight = "numberWeight"
        static let filledIcon = "filledIcon"
        static let menuBarIconColour = "menuBarIconColour"   // legacy bool, migrated below
        static let menuBarIconStyle = "menuBarIconStyle"
        static let hideSystemClock = "hideSystemClock"
        static let clickOpensNotificationCenter = "clickOpensNotificationCenter"
        static let notificationCenterAnimation = "notificationCenterAnimation"
        static let perDisplayIcons = "perDisplayIcons"
        static let displayStyles = "displayStyles"
        static let windowMarginGuard = "windowMarginGuard"
        static let windowMarginFrame = "windowMarginFrame"
        static let roundedBottomCorners = "roundedBottomCorners"
        static let roundedBottomCornerRadius = "roundedBottomCornerRadius"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Pin the inferred defaults on first launch, so what the menu shows and what the
    /// icon draws can never disagree about a key that does not exist (and a stale copy
    /// of the domain cannot silently flip the clock to 12-hour). The old single switch is
    /// copied into both new keys once.
    func materializeDefaults() {
        let legacy = defaults.object(forKey: Key.use24Hour).map { _ in defaults.bool(forKey: Key.use24Hour) }
            ?? DialMath.localeUses24Hour()
        if defaults.object(forKey: Key.iconUse24Hour) == nil {
            defaults.set(legacy, forKey: Key.iconUse24Hour)
        }
        if defaults.object(forKey: Key.menuUse24Hour) == nil {
            defaults.set(legacy, forKey: Key.menuUse24Hour)
        }
    }

    private func format(_ key: String) -> Bool {
        if defaults.object(forKey: key) == nil { return DialMath.localeUses24Hour() }
        return defaults.bool(forKey: key)
    }

    /// The dial.
    var iconUse24Hour: Bool {
        get { format(Key.iconUse24Hour) }
        set { defaults.set(newValue, forKey: Key.iconUse24Hour) }
    }

    /// The clock at the top of the menu.
    var menuUse24Hour: Bool {
        get { format(Key.menuUse24Hour) }
        set { defaults.set(newValue, forKey: Key.menuUse24Hour) }
    }


    /// Draws the icon at the menu bar's maximum (~24 pt) instead of the 22 pt tile.
    /// Solid ink disc with the numeral and hand knocked out.
    /// A red bead on the rim marks the minute instead of the hand.
    /// The hour numeral's weight, shared by the standard and rounded faces.
    enum NumberWeight: String, CaseIterable {
        case regular, medium, semibold, bold, heavy, black

        var weight: CGFloat {
            switch self {
            case .regular: return NSFont.Weight.regular.rawValue
            case .medium: return NSFont.Weight.medium.rawValue
            case .semibold: return NSFont.Weight.semibold.rawValue
            case .bold: return NSFont.Weight.bold.rawValue
            case .heavy: return NSFont.Weight.heavy.rawValue
            case .black: return NSFont.Weight.black.rawValue
            }
        }

        var title: String {
            switch self {
            case .regular: return "Regular"
            case .medium: return "Medium"
            case .semibold: return "Semibold"
            case .bold: return "Bold"
            case .heavy: return "Heavy"
            case .black: return "Black"
            }
        }
    }

    var numberWeight: NumberWeight {
        get {
            guard let raw = defaults.string(forKey: Key.numberWeight),
                  let weight = NumberWeight(rawValue: raw) else { return .bold }
            return weight
        }
        set { defaults.set(newValue.rawValue, forKey: Key.numberWeight) }
    }

    /// The hour numeral in the menu bar: the default system face or the rounded one.
    var roundedNumber: Bool {
        get { defaults.bool(forKey: Key.roundedNumber) }
        set { defaults.set(newValue, forKey: Key.roundedNumber) }
    }

    /// How the minute is marked in the menu bar.
    enum MinuteHand: String {
        case bar
        case dot
    }

    var minuteHand: MinuteHand {
        get { redDot ? .dot : .bar }
        set { redDot = newValue == .dot }
    }

    var redDot: Bool {
        get { defaults.bool(forKey: Key.redDot) }
        set { defaults.set(newValue, forKey: Key.redDot) }
    }

    /// The bead's ink. A colour is stored as "r,g,b" so the defaults stay readable; the
    /// self-coloured bead is the string "invert".
    var dotInk: MinuteDot.Ink {
        get {
            let raw = defaults.string(forKey: Key.dotColor)
            // Invert is the default: the minute marks itself in the icon's own ink.
            guard let raw, raw != "invert" else { return .invert }
            let parts = raw.split(separator: ",").compactMap { Double($0) }
            guard parts.count == 3 else { return .invert }
            return .colour(NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: 1))
        }
        set {
            switch newValue {
            case .invert:
                defaults.set("invert", forKey: Key.dotColor)
            case .colour(let colour):
                let srgb = colour.usingColorSpace(.sRGB) ?? .systemRed
                defaults.set(String(format: "%.4f,%.4f,%.4f", srgb.redComponent,
                                    srgb.greenComponent, srgb.blueComponent),
                             forKey: Key.dotColor)
            }
        }
    }

    /// How the menu-bar icon is inked: the system's tint, always black, or the icon's own colour.
    var menuBarIconStyle: MenuBarIconStyle {
        get {
            if let raw = defaults.string(forKey: Key.menuBarIconStyle),
               let style = MenuBarIconStyle(rawValue: raw) {
                return style
            }
            // The first version offered only Tint / Colour as a switch.
            return defaults.bool(forKey: Key.menuBarIconColour) ? .colour : .tint
        }
        set { defaults.set(newValue.rawValue, forKey: Key.menuBarIconStyle) }
    }

    var filledIcon: Bool {
        get { defaults.bool(forKey: Key.filledIcon) }
        set { defaults.set(newValue, forKey: Key.filledIcon) }
    }

    /// Hides Apple's own menu-bar clock while chapter runs (private API, unsupported).
    var hideSystemClock: Bool {
        get { defaults.bool(forKey: Key.hideSystemClock) }
        set { defaults.set(newValue, forKey: Key.hideSystemClock) }
    }

    /// Plain-clicking the menu-bar icon toggles Notification Center via a synthetic trackpad
    /// right-edge swipe; ⌘-click or right-click opens jump hour's settings panel.
    var clickOpensNotificationCenter: Bool {
        get { defaults.bool(forKey: Key.clickOpensNotificationCenter) }
        set { defaults.set(newValue, forKey: Key.clickOpensNotificationCenter) }
    }

    /// Whether clicking the menu-bar icon slides Notification Center smoothly or snaps it open.
    var notificationCenterAnimation: NotificationCenterAnimation {
        get {
            guard let raw = defaults.string(forKey: Key.notificationCenterAnimation),
                  let style = NotificationCenterAnimation(rawValue: raw) else { return .slide }
            return style
        }
        set { defaults.set(newValue.rawValue, forKey: Key.notificationCenterAnimation) }
    }

    /// Leaves 20 pt around filled windows so the focused menu bar keeps its light treatment
    /// instead of dimming to white icons. Off by default because it needs Accessibility access.
    var windowMarginGuard: Bool {
        get { defaults.bool(forKey: Key.windowMarginGuard) }
        set { defaults.set(newValue, forKey: Key.windowMarginGuard) }
    }

    /// Frames each display around the 20 pt margins as a continuation of the menu bar so stacked
    /// window drop shadows are hidden cleanly. On by default whenever `windowMarginGuard` is on.
    var windowMarginFrame: Bool {
        get {
            if defaults.object(forKey: Key.windowMarginFrame) == nil { return true }
            return defaults.bool(forKey: Key.windowMarginFrame)
        }
        set { defaults.set(newValue, forKey: Key.windowMarginFrame) }
    }

    /// Rounds the built-in display's bottom outer corners to match the physical top bezel.
    var roundedBottomCorners: Bool {
        get { defaults.bool(forKey: Key.roundedBottomCorners) }
        set { defaults.set(newValue, forKey: Key.roundedBottomCorners) }
    }

    /// Optional point radius override for the built-in display's rounded bottom corners.
    /// `nil` automatically matches the display's physical top-bezel curve (~3.75 mm).
    var roundedBottomCornerRadius: CGFloat? {
        get {
            guard defaults.object(forKey: Key.roundedBottomCornerRadius) != nil else { return nil }
            let value = defaults.double(forKey: Key.roundedBottomCornerRadius)
            return value > 0 ? CGFloat(value) : nil
        }
        set {
            if let newValue, newValue > 0 {
                defaults.set(Double(newValue), forKey: Key.roundedBottomCornerRadius)
            } else {
                defaults.removeObject(forKey: Key.roundedBottomCornerRadius)
            }
        }
    }

    /// The menu-bar hand: a uniform stem (bar) or the tapered wedge.

    /// One icon per display, drawn in overlay windows, so each display can use its own size and
    /// style. Off restores the single icon drawn inside the status item.
    var perDisplayIcons: Bool {
        get {
            if defaults.object(forKey: Key.perDisplayIcons) == nil { return true }
            return defaults.bool(forKey: Key.perDisplayIcons)
        }
        set { defaults.set(newValue, forKey: Key.perDisplayIcons) }
    }

    /// Per-display overrides, keyed by CoreGraphics display UUID.
    func displayStyle(for key: String) -> DisplayStyle {
        displayStyles[key] ?? DisplayStyle()
    }

    func setDisplayStyle(_ style: DisplayStyle, for key: String) {
        var styles = displayStyles
        if style.isEmpty {
            styles[key] = nil
        } else {
            styles[key] = style
        }
        displayStyles = styles
    }

    var displayStyles: [String: DisplayStyle] {
        get { DisplayStyleStore.decode(defaults.data(forKey: Key.displayStyles)) }
        set { defaults.set(DisplayStyleStore.encode(newValue), forKey: Key.displayStyles) }
    }


}

/// The menu-bar hand's shape. The widget has its own Hand Style option.
