import AppKit
import SwiftUI
import WidgetKit

/// The menu panel's state and commands. The view is a pure function of `state`; every command
/// writes the matching preference, refreshes the menu-bar icon and republishes.
@MainActor
final class MenuPanelModel: NSObject, ObservableObject {
    struct DisplayRow: Identifiable {
        let id: String
        let name: String
        var filled: Bool
        var side: CGFloat?
    }

    struct State {
        // Clock
        var now = Date()
        var time = ""
        var hourText = ""
        var minuteText = ""
        var meridiem: String?
        var use24Hour = true

        // Calendar
        var months: [MonthGrid] = []
        var monthOffset = 0

        // Icon
        var accent = PanelPalette.defaultAccent
        var iconStyle: MenuBarIconStyle = .tint
        var minuteAccent = PanelPalette.defaultAccent
        var barIsDark = false
        var preview: NSImage?
        var icon24 = false
        var minuteHand: Preferences.MinuteHand = .bar
        var rounded = false
        var weight: Preferences.NumberWeight = .bold
        var ink: MinuteDot.Ink = .invert
        var filled = false
        var perDisplay = false
        var displays: [DisplayRow] = []

        // App
        var clockAvailable = false
        var clockHidden = false
        var clickOpensNotificationCenter = false
        var notificationCenterAnimation: NotificationCenterAnimation = .slide
        var notificationCenterAvailable = false
        var notificationCenterTrusted = true
        var loginEnabled = false
        var loginError: String?
        var windowMargin = false
        var windowMarginFrame = true
        var windowMarginAvailable = true
        var windowMarginHelperBased = false
        var accessibilityTrusted = true
        var roundedBottomCorners = false
        var roundedBottomCornerRadius: CGFloat? = nil
        var hasBuiltinDisplay = false
        var updatesAvailable = false
    }

    @Published private(set) var state = State()

    private let prefs: Preferences
    /// Called after every command; the host refreshes the menu-bar icon and re-measures the panel.
    var onChange: () -> Void
    /// Whether the menu bar tints the template white, so the preview and its strip match the bar.
    var barIsDark = false
    /// The host closes the panel before the system colour panel opens.
    var onWillOpenColourPanel: (() -> Void)?
    private var monthAnchor = Date()
    private var previewKey = ""
    private var monthsKey = ""

    init(prefs: Preferences, onChange: @escaping () -> Void, now: Date = Date()) {
        self.prefs = prefs
        self.onChange = onChange
        super.init()
        monthAnchor = now
        refresh(now: now)
    }

    // MARK: - Refresh

    func refresh(now: Date = Date()) {
        var next = State()
        next.now = now
        next.use24Hour = prefs.menuUse24Hour
        let hero = TimeFormat.hero(from: now, use24Hour: prefs.menuUse24Hour)
        next.time = hero.time
        next.meridiem = hero.meridiem
        let parts = hero.time.split(separator: ":", maxSplits: 1).map(String.init)
        next.hourText = parts.first ?? hero.time
        next.minuteText = parts.count > 1 ? parts[1] : ""

        next.months = months(now: now)
        next.monthOffset = monthOffset
        next.accent = accent()
        next.iconStyle = prefs.menuBarIconStyle
        next.minuteAccent = PanelPalette.paler(next.accent)
        next.barIsDark = barIsDark
        next.preview = preview(now: now)

        next.icon24 = prefs.iconUse24Hour
        next.minuteHand = prefs.minuteHand
        next.rounded = prefs.roundedNumber
        next.weight = prefs.numberWeight
        next.ink = prefs.dotInk
        next.filled = prefs.filledIcon
        next.perDisplay = prefs.perDisplayIcons
        next.displays = displays()

        next.clockAvailable = SystemClockControl.isAvailable
        next.clockHidden = SystemClockControl.isClockHidden
        next.clickOpensNotificationCenter = prefs.clickOpensNotificationCenter
        next.notificationCenterAnimation = prefs.notificationCenterAnimation
        next.notificationCenterAvailable = NotificationCenterControl.isAvailable
        next.notificationCenterTrusted = NotificationCenterControl.isTrusted
        next.loginEnabled = LaunchAtLogin.isEnabled
        next.loginError = loginError
        next.windowMargin = prefs.windowMarginGuard
        next.windowMarginFrame = prefs.windowMarginFrame
        next.windowMarginAvailable = WindowMarginControl.isAvailable
        next.windowMarginHelperBased = WindowMarginControl.isHelperBased
        next.accessibilityTrusted = WindowMarginControl.isTrusted
        next.roundedBottomCorners = prefs.roundedBottomCorners
        next.roundedBottomCornerRadius = prefs.roundedBottomCornerRadius
        next.hasBuiltinDisplay = NSScreen.screens.contains { screen in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
                return false
            }
            return CGDisplayIsBuiltin(CGDirectDisplayID(id)) != 0
        }
        next.updatesAvailable = UpdaterController.shared.isAvailable

        state = next
    }

    // MARK: - Calendar

    var monthOffset: Int = 0

    func showPreviousMonths() {
        monthOffset -= 1
        monthsKey = ""
        refresh()
    }

    func showNextMonths() {
        monthOffset += 1
        monthsKey = ""
        refresh()
    }

    func showThisMonth() {
        monthOffset = 0
        monthAnchor = Date()
        monthsKey = ""
        refresh()
    }

    private func months(now: Date) -> [MonthGrid] {
        let calendar = Calendar.current
        let key = "\(calendar.startOfDay(for: monthAnchor))|\(monthOffset)|\(calendar.startOfDay(for: now))"
        if key == monthsKey, !state.months.isEmpty { return state.months }
        monthsKey = key
        return MonthGrid.pair(anchor: monthAnchor, offset: monthOffset, calendar: calendar,
                              locale: .current, today: now)
    }

    // MARK: - Icon preview

    /// The ink the icon draws in when it is not left to the system's monochrome tint.
    static func iconInk(for style: MenuBarIconStyle, prefs: Preferences) -> NSColor? {
        switch style {
        case .tint: return nil
        case .black: return .black
        case .colour:
            if case .colour(let colour) = prefs.dotInk { return colour }
            return PanelPalette.defaultAccent
        }
    }

    private func accent() -> NSColor {
        if case .colour(let colour) = prefs.dotInk { return colour }
        return PanelPalette.defaultAccent
    }

    private func preview(now: Date) -> NSImage? {
        let side: CGFloat = 96
        let hour = DialMath.hour(from: now)
        let hourText = DialMath.hourText(hour: hour, use24Hour: prefs.iconUse24Hour)
        let fraction = CGFloat(DialMath.minuteFraction(minute: DialMath.minute(from: now)))
        let key = "\(hourText)|\(Int(fraction * 60))|\(prefs.filledIcon)|\(prefs.roundedNumber)|"
            + "\(prefs.numberWeight.rawValue)|\(prefs.iconUse24Hour)|\(barIsDark)|"
            + "\(String(describing: prefs.dotInk))"
        if key == previewKey, let preview = state.preview { return preview }
        let mark = MinuteMark.plan(prefs: prefs, side: side, fraction: fraction,
                                   filled: prefs.filledIcon, barIsDark: barIsDark,
                                   hourText: hourText)
        let template = IconFactory.icon(hourText: hourText, minuteFraction: fraction, scale: 2,
                                        side: side, metrics: MinuteMark.metrics(prefs: prefs),
                                        filled: prefs.filledIcon,
                                        drawsHand: mark.drawsTemplateHand,
                                        invertBead: mark.invertBead)
        let underlay = mark.colorUnderlay.map { colour in
            IconFactory.colorUnderlay(hourText: hourText, minuteFraction: fraction, scale: 2,
                                      side: side, color: colour,
                                      metrics: MinuteMark.metrics(prefs: prefs))
        }
        let image = MenuPanelPreview.tinted(template, underlay: underlay, side: side, scale: 2,
                                            barIsDark: barIsDark, bead: mark.bead, hand: mark.hand,
                                            ink: prefs.menuBarIconStyle == .tint ? nil
                                                : (prefs.menuBarIconStyle == .black ? .black : accent()))
        previewKey = key
        return image
    }

    // MARK: - Commands: icon

    func setIcon24(_ on: Bool) { prefs.iconUse24Hour = on; changed() }
    func setMinuteHand(_ style: Preferences.MinuteHand) { prefs.minuteHand = style; changed() }
    func setNumberRounded(_ rounded: Bool) { prefs.roundedNumber = rounded; changed() }
    func setWeight(_ weight: Preferences.NumberWeight) { prefs.numberWeight = weight; changed() }
    func setFilled(_ on: Bool) { prefs.filledIcon = on; changed() }

    func setIconStyle(_ style: MenuBarIconStyle) { prefs.menuBarIconStyle = style; changed() }
    func setPerDisplay(_ on: Bool) { prefs.perDisplayIcons = on; changed() }

    func setInk(_ ink: MinuteDot.Ink) {
        prefs.dotInk = ink
        changed()
    }

    /// The system colour panel, for anything the swatches do not cover.
    func chooseCustomColour() {
        onWillOpenColourPanel?()
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.isContinuous = true
        if case .colour(let colour) = prefs.dotInk { panel.color = colour }
        panel.setTarget(self)
        panel.setAction(#selector(dotColourChanged(_:)))
        NSApp.activate(ignoringOtherApps: true)
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    @objc private func dotColourChanged(_ sender: NSColorPanel) {
        prefs.dotInk = .colour(sender.color)
        changed()
    }

    // MARK: - Commands: menu

    func setMenu24(_ on: Bool) { prefs.menuUse24Hour = on; changed() }

    // MARK: - Commands: per display

    func setDisplayFilled(key: String, _ on: Bool) {
        var style = prefs.displayStyle(for: key)
        style.filled = on
        prefs.setDisplayStyle(style, for: key)
        changed()
    }

    func setDisplaySize(key: String, side: CGFloat?) {
        var style = prefs.displayStyle(for: key)
        style.side = side
        prefs.setDisplayStyle(style, for: key)
        changed()
    }

    func resetDisplayStyle(key: String) {
        prefs.setDisplayStyle(DisplayStyle(), for: key)
        changed()
    }

    private func displays() -> [DisplayRow] {
        NSScreen.screens.map { screen in
            let key = MenuBarOverlayController.displayKey(for: screen)
            let style = prefs.displayStyle(for: key)
            return DisplayRow(id: key, name: screen.localizedName,
                              filled: style.filled ?? prefs.filledIcon, side: style.side)
        }
    }

    // MARK: - Commands: app

    func setClockHidden(_ hidden: Bool) {
        guard SystemClockControl.isAvailable else {
            presentClockHelperMissing()
            return
        }
        SystemClockControl.setClockHidden(hidden)
        prefs.hideSystemClock = hidden
        changed()
    }

    func setClickOpensNotificationCenter(_ enabled: Bool) {
        guard NotificationCenterControl.isAvailable else { return }
        prefs.clickOpensNotificationCenter = enabled
        if enabled && !NotificationCenterControl.isTrusted {
            NSApp.activate(ignoringOtherApps: true)
            _ = NotificationCenterControl.requestAccess()
        }
        changed()
    }

    func setNotificationCenterAnimation(_ animation: NotificationCenterAnimation) {
        guard NotificationCenterControl.isAvailable else { return }
        prefs.notificationCenterAnimation = animation
        changed()
    }

    func openNotificationCenterAccessibilitySettings() {
        NotificationCenterControl.openAccessibilitySettings()
    }

    /// The window-margin guard. The direct build runs it in-process and needs Accessibility;
    /// the App Store build drives the separately distributed helper.
    func setWindowMargin(_ enabled: Bool) {
        if enabled && !WindowMarginControl.isAvailable {
            presentWindowHelperMissing()
            return
        }
        prefs.windowMarginGuard = enabled
        if enabled && !WindowMarginControl.isHelperBased && !WindowMarginControl.isTrusted {
            // The system prompt adds jump hour to System Settings > Privacy & Security >
            // Accessibility. The panel keeps explaining it until the grant lands.
            NSApp.activate(ignoringOtherApps: true)
            _ = WindowMarginControl.requestAccessibility()
        }
        WindowMarginControl.setEnabled(enabled)
        changed()
    }

    func setWindowMarginFrame(_ enabled: Bool) {
        prefs.windowMarginFrame = enabled
        changed()
    }

    func setRoundedBottomCorners(_ enabled: Bool) {
        prefs.roundedBottomCorners = enabled
        changed()
    }

    func setRoundedBottomCornerRadius(_ radius: CGFloat?) {
        prefs.roundedBottomCornerRadius = radius
        changed()
    }

    func openWindowMarginAccessibilitySettings() {
        WindowMarginControl.openAccessibilitySettings()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginError = LaunchAtLogin.set(enabled)
        changed()
    }

    func checkForUpdates() {
        UpdaterController.shared.checkForUpdates()
    }

    func quit() {
        NSApp.terminate(nil)
    }

    var loginError: String?

    private func presentClockHelperMissing() {
        let alert = NSAlert()
        alert.messageText = "Install the clock helper first"
        alert.informativeText = "Hiding the menu-bar clock needs the separate \"jump hour clock helper\" "
            + "app. Install it, then try again — the dial itself works without it."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func presentWindowHelperMissing() {
        let alert = NSAlert()
        if WindowMarginControl.helperInstalled {
            alert.messageText = "Update the clock helper"
            alert.informativeText = "The installed \"jump hour clock helper\" predates the window-margin "
                + "feature. Install the latest helper, then try again."
        } else {
            alert.messageText = "Install the clock helper first"
            alert.informativeText = "The window margin needs the separate \"jump hour clock helper\" app. "
                + "It also hides the system clock. Install it, then try again."
        }
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Change

    private func changed() {
        previewKey = ""
        monthsKey = ""
        onChange()
        refresh()
    }
}

/// Renders the menu-bar icon for the panel: the template tinted the way a light bar tints it,
/// then the bead or coloured hand painted over it.
enum MenuPanelPreview {
    static func tinted(_ template: NSImage, underlay: NSImage? = nil, side: CGFloat, scale: CGFloat,
                       barIsDark: Bool, bead: MinuteDot?, hand: MinuteHandPaint?,
                       ink: NSColor? = nil) -> NSImage? {
        let pixels = Int(side * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: side, height: side)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let rect = NSRect(x: 0, y: 0, width: side, height: side)
        // The strip follows the bar: white ink on a dark bar, black ink on a light one - unless
        // the icon is drawn in its own colour.
        let tint = ink ?? (barIsDark ? NSColor.white : NSColor.black)
        MenuBarIconCompositor.draw(template: template, underlay: underlay, in: rect, tint: tint,
                                   bead: bead, hand: hand, side: side)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        return image
    }
}

/// The panel's colours and the minute-ink swatches.
enum PanelPalette {
    static let background = Color(red: 0.043, green: 0.043, blue: 0.047)
    static let card = Color.white.opacity(0.05)
    static let cardBorder = Color.white.opacity(0.07)
    static let secondary = Color.white.opacity(0.56)
    static let tertiary = Color.white.opacity(0.34)
    static let hairline = Color.white.opacity(0.08)
    /// The reference image's warm accent, used until a colour is chosen.
    static let defaultAccent = NSColor(srgbRed: 252 / 255, green: 93 / 255, blue: 76 / 255, alpha: 1)

    struct Swatch: Identifiable {
        let id: String
        let name: String
        let ink: MinuteDot.Ink
        let colour: NSColor
    }

    /// The system colours are dynamic: resolving them once keeps the swatch, the stored ink and
    /// the menu-bar renderer on the same sRGB values whatever appearance is current.
    private static func fixed(_ colour: NSColor) -> NSColor {
        colour.usingColorSpace(.sRGB) ?? colour
    }

    static let swatches: [Swatch] = [
        Swatch(id: "invert", name: "Invert", ink: .invert, colour: .labelColor),
        Swatch(id: "red", name: "Red", ink: .colour(fixed(.systemRed)), colour: fixed(.systemRed)),
        Swatch(id: "orange", name: "Orange", ink: .colour(fixed(.systemOrange)), colour: fixed(.systemOrange)),
        Swatch(id: "yellow", name: "Yellow", ink: .colour(fixed(.systemYellow)), colour: fixed(.systemYellow)),
        Swatch(id: "green", name: "Green", ink: .colour(fixed(.systemGreen)), colour: fixed(.systemGreen)),
        Swatch(id: "mint", name: "Mint", ink: .colour(fixed(.systemMint)), colour: fixed(.systemMint)),
        Swatch(id: "teal", name: "Teal", ink: .colour(fixed(.systemTeal)), colour: fixed(.systemTeal)),
        Swatch(id: "blue", name: "Blue", ink: .colour(fixed(.systemBlue)), colour: fixed(.systemBlue)),
        Swatch(id: "indigo", name: "Indigo", ink: .colour(fixed(.systemIndigo)), colour: fixed(.systemIndigo)),
        Swatch(id: "purple", name: "Purple", ink: .colour(fixed(.systemPurple)), colour: fixed(.systemPurple)),
        Swatch(id: "pink", name: "Pink", ink: .colour(fixed(.systemPink)), colour: fixed(.systemPink)),
    ]

    /// The minute digits' tint: the accent mixed towards white, so the two halves of the time
    /// read as two tones of one colour on the dark panel.
    static func paler(_ colour: NSColor) -> NSColor {
        paled(colour, by: 0.42)
    }

    /// The accent mixed towards white. The hero's ghost copies use two of these.
    static func paled(_ colour: NSColor, by amount: CGFloat) -> NSColor {
        guard let c = colour.usingColorSpace(.sRGB) else { return colour }
        let mix: (CGFloat) -> CGFloat = { value in value + (1 - value) * amount }
        return NSColor(srgbRed: mix(c.redComponent), green: mix(c.greenComponent),
                       blue: mix(c.blueComponent), alpha: 1)
    }

    static func matches(_ lhs: MinuteDot.Ink, _ rhs: MinuteDot.Ink) -> Bool {
        switch (lhs, rhs) {
        case (.invert, .invert): return true
        case (.colour(let a), .colour(let b)):
            guard let x = a.usingColorSpace(.sRGB), let y = b.usingColorSpace(.sRGB) else { return false }
            return abs(x.redComponent - y.redComponent) < 0.01
                && abs(x.greenComponent - y.greenComponent) < 0.01
                && abs(x.blueComponent - y.blueComponent) < 0.01
        default: return false
        }
    }
}
