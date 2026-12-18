import AppKit

/// Owns the menu-bar item: the icon, the panel it opens, and the once-a-minute redraw.
@MainActor
final class StatusItemController: NSObject {
    let prefs: Preferences
    private let item: NSStatusItem
    private let iconView = ClockIconView(frame: .zero)
    private var panelHost: MenuPanelHost!

    private var minuteTimer: Timer?
    private let overlays = MenuBarOverlayController()
    private let displayFrames = DisplayFrameOverlayController()
    private let screenCorners = ScreenCornerOverlayController()
    private var positionTimer: Timer?
    private var lastReportedGap: CGFloat?
    private var commandClickTap: CFMachPort?
    private var commandClickSource: CFRunLoopSource?
    private var commandClickTracker = StatusItemCommandClick()
    var lastIconKey = ""

    init(prefs: Preferences) {
        self.prefs = prefs
        item = NSStatusBar.system.statusItem(withLength: IconFactory.side)
        item.isVisible = true
        super.init()

        // The icon is drawn by a subview, not assigned as `button.image`: the system dims
        // status-bar images on a menu bar whose display is not the focused one, and a
        // custom view's drawing stays at full opacity.
        if let button = item.button {
            iconView.frame = button.bounds
            iconView.autoresizingMask = [.width, .height]
            button.addSubview(iconView)
        }
        iconView.onClick = { [weak self] in self?.handlePrimaryClick() }
        iconView.onSecondaryClick = { [weak self] in self?.handleSecondaryClick() }
        iconView.onAppearanceChange = { [weak self] in
            self?.lastIconKey = ""
            self?.refresh(force: true)
            self?.syncDisplayFrames()
        }
        panelHost = MenuPanelHost(prefs: prefs) { [weak self] in
            self?.refreshForPreferences()
        }

        refresh(force: true)
        syncDisplayFrames()
        #if !MAS_HELPER
        WindowMarginGuard.shared.onFullscreenDisplaysChanged = { [weak self] keys in
            Task { @MainActor in
                self?.displayFrames.applyFullscreenDisplayKeys(keys)
            }
        }
        #endif
        syncCommandClickMonitor()
        scheduleTick()
        observeEnvironment()
    }

    /// Plain-clicking the status item toggles Notification Center when enabled (without disturbing
    /// `Hide System Clock`), or opens jump hour's panel otherwise.
    private func handlePrimaryClick() {
        if prefs.clickOpensNotificationCenter && NotificationCenterControl.isAvailable {
            if commandClickTap == nil { syncCommandClickMonitor() }
            if panelHost.isVisible {
                panelHost.hide()
                return
            }
            let wasOpen = NotificationCenterControl.isNotificationCenterOpen()
            if NotificationCenterControl.toggle(wasOpenAtClick: wasOpen) {
                return
            }
        }
        togglePanel()
    }

    private func handleSecondaryClick() {
        commandClickTracker.reset()
        togglePanel()
    }

    /// The view swallows the button's clicks, so the panel is opened here.
    private func togglePanel() {
        guard let button = item.button else { return }
        panelHost.toggle(relativeTo: button)
    }

    /// On macOS 27, `MenuBarAgent` intercepts `⌘-leftMouseDown` on menu-bar status items before
    /// AppKit delivers the event to `NSStatusBarWindow` (so local monitors never see it). A
    /// session-level `.listenOnly` `CGEventTap` observes `⌘-click` upstream of `MenuBarAgent`
    /// without altering or blocking any event, letting a stationary `⌘-click` open `jump hour`'s
    /// settings panel while `⌘-drag` continues to reorder menu-bar icons natively.
    private func syncCommandClickMonitor() {
        #if !MAS_HELPER
        let shouldMonitor = prefs.clickOpensNotificationCenter && NotificationCenterControl.isAvailable
        if shouldMonitor, commandClickTap == nil {
            let mask: CGEventMask =
                (1 << CGEventType.leftMouseDown.rawValue) |
                (1 << CGEventType.leftMouseDragged.rawValue) |
                (1 << CGEventType.leftMouseUp.rawValue)
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            let callback: CGEventTapCallBack = { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<StatusItemController>.fromOpaque(refcon).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    MainActor.assumeIsolated {
                        if let tap = controller.commandClickTap {
                            CGEvent.tapEnable(tap: tap, enable: true)
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }
                MainActor.assumeIsolated {
                    controller.handleCommandClickCGEvent(type: type, event: event)
                }
                return Unmanaged.passUnretained(event)
            }
            guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                              place: .headInsertEventTap,
                                              options: .listenOnly,
                                              eventsOfInterest: mask,
                                              callback: callback,
                                              userInfo: userInfo) else {
                return
            }
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            commandClickTap = tap
            commandClickSource = source
        } else if !shouldMonitor {
            tearDownCommandClickTap()
        }
        #endif
    }

    private func tearDownCommandClickTap() {
        if let tap = commandClickTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            commandClickTap = nil
        }
        if let source = commandClickSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            commandClickSource = nil
        }
        commandClickTracker.reset()
    }

    private func handleCommandClickCGEvent(type: CGEventType, event: CGEvent) {
        let location = event.location
        switch type {
        case .leftMouseDown:
            let hasCommand = event.flags.contains(.maskCommand) && !event.flags.contains(.maskControl)
            commandClickTracker.mouseDown(at: location,
                                          hasCommand: hasCommand,
                                          inHitRects: statusItemCGHitRects(),
                                          panelOpen: panelHost.isVisible)
        case .leftMouseDragged:
            commandClickTracker.mouseDragged(to: location)
        case .leftMouseUp:
            let action = commandClickTracker.mouseUp(at: location)
            guard action != .none else { return }
            // Let MenuBarAgent finish handling the ⌘-mouseUp before activating jump hour's panel.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                guard let self, let button = self.item.button else { return }
                switch action {
                case .openPanel:
                    if !self.panelHost.isVisible {
                        self.panelHost.show(relativeTo: button)
                    }
                case .closePanel:
                    self.panelHost.hide()
                case .none:
                    break
                }
            }
        default:
            break
        }
    }

    /// Screen-space rectangles (in CoreGraphics global top-left coordinates) covering `jump hour`'s
    /// menu-bar icon on the active bar and any secondary-display bars.
    private func statusItemCGHitRects() -> [CGRect] {
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return [] }
        var rects: [CGRect] = []
        if let button = item.button, let window = button.window, window.frame.height >= 10 {
            let appKitRect = window.convertToScreen(button.convert(button.bounds, to: nil))
            if appKitRect.width > 0 && appKitRect.height > 0 {
                rects.append(StatusItemCommandClick.cgRect(fromAppKit: appKitRect,
                                                           primaryScreenHeight: primaryHeight))
            }
        }
        if let gap = itemRightGap() {
            let width = max(IconFactory.side, item.length)
            for screen in NSScreen.screens {
                let bar = MenuBarOverlayController.barHeight(for: screen)
                guard bar > 0 else { continue }
                let appKitRect = CGRect(x: screen.frame.maxX - gap - width,
                                        y: screen.frame.maxY - bar,
                                        width: width,
                                        height: bar)
                rects.append(StatusItemCommandClick.cgRect(fromAppKit: appKitRect,
                                                           primaryScreenHeight: primaryHeight))
            }
        }
        return rects
    }

    // MARK: - The icon

    private func refresh(force: Bool) {
        let now = Date()
        let hourText = DialMath.hourText(hour: DialMath.hour(from: now), use24Hour: prefs.iconUse24Hour)
        let minute = DialMath.minute(from: now)
        let fraction = DialMath.minuteFraction(minute: minute)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let perDisplay = prefs.perDisplayIcons
        let key = "\(hourText)|\(minute)|\(prefs.filledIcon)|\(prefs.roundedNumber)|\(prefs.numberWeight.rawValue)|"
            + "\(prefs.menuBarIconStyle.rawValue)|\(scale)|\(iconSide)|\(perDisplay)"

        guard force || key != lastIconKey else { return }
        lastIconKey = key

        if perDisplay {
            drawPerDisplay(hourText: hourText, fraction: fraction, scale: scale, now: now)
        } else {
            overlays.removeAll()
            drawInItem(hourText: hourText, fraction: fraction, scale: scale, now: now)
        }
        watchItemPosition(perDisplay)

        let time = Self.timeString(now, use24Hour: prefs.iconUse24Hour)
        item.button?.toolTip = time
        item.button?.setAccessibilityLabel(time)
    }

    /// The single icon inside the status item: what every display clones, clipped to the tile.
    private func drawInItem(hourText: String, fraction: CGFloat, scale: CGFloat, now: Date) {
        let mark = MinuteMark.plan(prefs: prefs, side: iconSide, fraction: fraction,
                                   filled: prefs.filledIcon,
                                   barIsDark: MinuteMark.isDark(item.button?.effectiveAppearance),
                                   hourText: hourText)
        let image = IconFactory.icon(hourText: hourText,
                                     minuteFraction: fraction,
                                     scale: scale,
                                     side: iconSide,
                                     metrics: MinuteMark.metrics(prefs: prefs),
                                     filled: prefs.filledIcon,
                                     drawsHand: mark.drawsTemplateHand,
                                     invertBead: mark.invertBead)
        let underlay = mark.colorUnderlay.map { colour in
            IconFactory.colorUnderlay(hourText: hourText, minuteFraction: fraction,
                                      scale: scale, side: iconSide, color: colour,
                                      metrics: MinuteMark.metrics(prefs: prefs))
        }
        // The bar clips an item's drawing at about (length - 4) wide.
        item.length = max(iconSide, ceil(image.size.width))
        if let button = item.button {
            iconView.frame = iconSide > button.bounds.height
                ? NSRect(x: 0, y: (button.bounds.height - iconSide) / 2,
                         width: button.bounds.width, height: iconSide)
                : button.bounds
        }
        iconView.setImage(image)
        iconView.underlayImage = underlay
        iconView.ink = MenuPanelModel.iconInk(for: prefs.menuBarIconStyle, prefs: prefs)
        iconView.adaptsInk = prefs.menuBarIconStyle != .black
        iconView.minuteDot = mark.bead
        iconView.minuteHand = mark.hand
    }

    /// One overlay window per display, each with its own size and style. The item itself draws
    /// nothing but keeps the click target and the slot width.
    private func drawPerDisplay(hourText: String, fraction: CGFloat, scale: CGFloat, now: Date) {
        let screens = NSScreen.screens
        guard !screens.isEmpty, let gap = itemRightGap() else {
            overlays.removeAll()
            drawInItem(hourText: hourText, fraction: fraction, scale: scale, now: now)
            return
        }

        // Pass one: each display's side (its own override, else the tile or the bar's padding).
        var entries: [(key: String, screen: NSScreen, style: DisplayStyle, side: CGFloat, image: NSImage)] = []
        var widest: CGFloat = IconFactory.side
        for screen in screens {
            let key = MenuBarOverlayController.displayKey(for: screen)
            let style = prefs.displayStyle(for: key)
            let bar = MenuBarOverlayController.barHeight(for: screen)
            _ = bar
            let automatic = OverlayGeometry.minSide
            let resolved = style.resolved(side: style.side ?? automatic,
                                          filled: prefs.filledIcon)
            let mark = MinuteMark.plan(prefs: prefs, side: resolved.side, fraction: fraction,
                                       filled: resolved.filled, hourText: hourText)
            let image = IconFactory.icon(hourText: hourText,
                                         minuteFraction: fraction,
                                         scale: screen.backingScaleFactor,
                                         side: resolved.side,
                                         metrics: MinuteMark.metrics(prefs: prefs),
                                         filled: resolved.filled,
                                         drawsHand: mark.drawsTemplateHand,
                                         invertBead: mark.invertBead)
            widest = max(widest, image.size.width)
            entries.append((key, screen, style, resolved.side, image))
        }

        item.length = max(ceil(widest) + 4, 0)
        if let button = item.button { iconView.frame = button.bounds }
        // Debug builds draw the time inside the item so the item's real slot can be found on screen.
        iconView.setImage(ProcessInfo.processInfo.environment["JUMPHOUR_DEBUG"] != nil
            ? DigitalClock.image(text: "DBG", scale: scale)
            : nil)
        // The item's own view is covered by the overlays; keep it in step anyway.
        let itemBarIsDark = MinuteMark.isDark(item.button?.effectiveAppearance)
        let itemMark = MinuteMark.plan(prefs: prefs, side: iconSide, fraction: fraction,
                                       filled: prefs.filledIcon, barIsDark: itemBarIsDark,
                                       hourText: hourText)
        iconView.minuteDot = itemMark.bead
        iconView.minuteHand = itemMark.hand
        iconView.underlayImage = itemMark.colorUnderlay.map { colour in
            IconFactory.colorUnderlay(hourText: hourText, minuteFraction: fraction,
                                      scale: scale, side: iconSide, color: colour,
                                      metrics: MinuteMark.metrics(prefs: prefs))
        }

        // Pass two: place the windows against the item's slot. Each display's bar has its own
        // appearance: the one that owns the item is vibrant and the item knows it; the others are
        // the plain material, which macOS 27 draws light even in Dark Mode — measured here at
        // RGB(166,194,199) with black system items while the focused bar was RGB(70,87,91). Using
        // the system appearance there painted white ink on a pale bar.
        let itemScreen = item.button?.window?.screen
        let vibrantAppearance = item.button?.effectiveAppearance
        let plainAppearance = NSAppearance(named: .aqua)
        let ink = MenuPanelModel.iconInk(for: prefs.menuBarIconStyle, prefs: prefs)
        var items: [(key: String, frame: CGRect, image: NSImage?, underlay: NSImage?,
                     appearance: NSAppearance?, dot: MinuteDot?, hand: MinuteHandPaint?,
                     ink: NSColor?, adaptsInk: Bool)] = []
        for entry in entries {
            let bar = MenuBarOverlayController.barHeight(for: entry.screen)
            let contentWidth = ceil(entry.image.size.width)
            guard let placement = OverlayGeometry.placement(screen: entry.screen.frame,
                                                            barHeight: bar,
                                                            side: entry.side,
                                                            itemRightGap: gap,
                                                            itemLength: max(item.length, contentWidth + 4)) else {
                continue
            }
            let appearance = (entry.screen == itemScreen) ? vibrantAppearance : plainAppearance
            let filled = entry.style.resolved(side: entry.side, filled: prefs.filledIcon).filled
            let mark = MinuteMark.plan(prefs: prefs, side: entry.side, fraction: fraction,
                                       filled: filled,
                                       barIsDark: MinuteMark.isDark(appearance),
                                       hourText: hourText)
            let underlay = mark.colorUnderlay.map { colour in
                IconFactory.colorUnderlay(hourText: hourText, minuteFraction: fraction,
                                          scale: entry.screen.backingScaleFactor,
                                          side: entry.side, color: colour,
                                          metrics: MinuteMark.metrics(prefs: prefs))
            }
            items.append((entry.key, placement.frame, entry.image, underlay, appearance,
                          mark.bead, mark.hand, ink,
                          prefs.menuBarIconStyle != .black))
        }
        overlays.update(items)
        if ProcessInfo.processInfo.environment["JUMPHOUR_DEBUG"] != nil {
            let button = item.button
            let win = button?.window
            let rect = button.flatMap { b in win.map { w in w.convertToScreen(b.convert(b.bounds, to: nil)) } }
            NSLog("per-display: gap=%.1f length=%.1f items=%@ win=%@ buttonRect=%@ screen=%@",
                  gap, item.length,
                  items.map { "\($0.key.suffix(6))@\(Int($0.frame.minX))x\(Int($0.frame.width))" }.joined(separator: ","),
                  win.map { "\($0.frame)" } ?? "nil",
                  rect.map { "\($0)" } ?? "nil",
                  win?.screen?.localizedName ?? "nil")
        }
    }

    /// Where the item's right edge sits relative to its bar's right edge. The same gap is used on
    /// every display, since the system lays the same items out on each bar.
    private func itemRightGap() -> CGFloat? {
        guard let button = item.button, let window = button.window,
              window.frame.height >= 10, window.screen != nil else {
            // Before the bar lays the item out the button lives in a zero-height placeholder.
            return nil
        }
        let rectOnScreen = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = window.screen, rectOnScreen.height > 0 else { return nil }
        return max(0, screen.frame.maxX - rectOnScreen.maxX)
    }

    /// Follow the item when the bar reflows (another app adds or removes a status item).
    private func watchItemPosition(_ on: Bool) {
        if on, positionTimer == nil {
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.itemPositionChanged()
            }
            RunLoop.main.add(timer, forMode: .common)
            positionTimer = timer
        } else if !on {
            positionTimer?.invalidate()
            positionTimer = nil
        }
    }

    private func itemPositionChanged() {
        // The menu bar window is the only signal for both cases: auto-hidden bars and bars a
        // full-screen app has taken over. Hide with it rather than floating over the app.
        if !MenuBarVisibility.isVisible() {
            overlays.hide()
            return
        }
        overlays.show()
        guard let gap = itemRightGap() else { return }
        if let last = lastReportedGap, abs(last - gap) < 0.5 { return }
        lastReportedGap = gap
        lastIconKey = ""
        refresh(force: true)
    }

    private var iconSide: CGFloat { IconFactory.side }

    /// Re-render at the new backing scale (mouse moved to another display).
    func reRenderIcon() {
        refresh(force: true)
    }

    /// A preference changed: rebuild the icon. The panel republishes its own state.
    func refreshForPreferences() {
        lastIconKey = ""
        refresh(force: true)
        syncDisplayFrames()
        syncCommandClickMonitor()
    }

    func tearDownOverlays() {
        #if !MAS_HELPER
        WindowMarginGuard.shared.onFullscreenDisplaysChanged = nil
        #endif
        tearDownCommandClickTap()
        overlays.removeAll()
        displayFrames.tearDown()
        screenCorners.tearDown()
    }

    private func syncDisplayFrames() {
        let active = prefs.windowMarginGuard && prefs.windowMarginFrame
        let focusedScreen = item.button?.window?.screen
        let focusedDark = item.button.map { MinuteMark.isDark($0.effectiveAppearance) }
        displayFrames.setEnabled(active,
                                 focusedScreen: focusedScreen,
                                 focusedBarIsDark: focusedDark)
        screenCorners.setEnabled(prefs.roundedBottomCorners,
                                 overrideRadius: prefs.roundedBottomCornerRadius)
    }

    // MARK: - Scheduling

    private func scheduleTick() {
        minuteTimer?.invalidate()
        let delay = max(0.05, DialMath.secondsToNextMinute(after: Date()))
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.refresh(force: true)
            self.scheduleTick()
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
    }

    private func tuneIn() {
        refresh(force: true)
        syncDisplayFrames()
        scheduleTick()
    }

    private func observeEnvironment() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.tuneIn()
        }
        // Overlays are windows above the menu bar: hide them when the session locks or the
        // displays sleep, and bring them back when the session returns.
        workspace.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.overlays.hide()
                self?.displayFrames.setSuspended(true)
                self?.screenCorners.setSuspended(true)
            }
        }
        workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.lastIconKey = ""
                self?.refresh(force: true)
                self?.displayFrames.setSuspended(false)
                self?.screenCorners.setSuspended(false)
                self?.syncDisplayFrames()
            }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.overlays.hide()
                self?.displayFrames.setSuspended(true)
                self?.screenCorners.setSuspended(true)
            }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.lastIconKey = ""
                self?.refresh(force: true)
                self?.displayFrames.setSuspended(false)
                self?.screenCorners.setSuspended(false)
                self?.syncDisplayFrames()
            }
        }

        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            Notification.Name.NSSystemClockDidChange,
            Notification.Name.NSSystemTimeZoneDidChange,
            NSApplication.didChangeScreenParametersNotification,
        ]
        for name in names {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.lastIconKey = ""
                self?.tuneIn()
            }
        }
    }

    // MARK: - Formatting

    static func timeString(_ date: Date, use24Hour: Bool) -> String {
        TimeFormat.string(from: date, use24Hour: use24Hour)
    }
}
