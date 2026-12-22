#if !MAS_HELPER
import AppKit
import ApplicationServices
import CoreGraphics
import os

/// Continuously enforces 20 pt left, right, and bottom margins (top flush with the menu bar) on
/// all standard macOS windows across every display.
///
/// Handles filled windows, macOS Left/Right/Quarter tiles, dragged windows, and oversized windows:
/// - Screen geometry is refreshed on the main thread (launch, screen-parameter changes, wake).
/// - Waits one tick for active drags or macOS tile animations to settle so it never fights the OS
///   mid-animation.
/// - Applies nudge-only writes (`setPosition`) when size already fits, or `Size → Position → Size`
///   when resizing; verifies against `plan.isWithinSafeFrame` (not brittle ±1 pt exact size
///   equality, so character-grid terminals and Electron windows settle cleanly).
/// - Falls back to `Window > Zoom` / `Window > Center` only when macOS's Fill/Tile state refuses
///   to unpin the window's height.
/// - Tracks backoff per `(windowID, roundedBounds)` so any new move, resize, or snap-back resets
///   immediately while genuinely immovable/non-resizable windows never spin CPU.
final class WindowMarginGuard {
    static let shared = WindowMarginGuard()

    /// Accessibility permission is granted to the process, so a helper process has its own grant.
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Ask macOS to add this process to System Settings > Privacy & Security > Accessibility.
    @discardableResult
    static func requestAccessibility() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private struct WindowKey: Hashable {
        let id: CGWindowID
        let x: Int
        let y: Int
        let w: Int
        let h: Int

        init(id: CGWindowID, rect: CGRect) {
            self.id = id
            self.x = Int(rect.minX.rounded())
            self.y = Int(rect.minY.rounded())
            self.w = Int(rect.width.rounded())
            self.h = Int(rect.height.rounded())
        }
    }

    private struct Backoff {
        var key: WindowKey
        var lastAttempt: Date
        var attempts: Int
    }

    private struct MotionState {
        var bounds: CGRect
        var stableTicks: Int
        var animated: Bool
    }

    private struct DisplayEntry {
        let snapshot: FullscreenDisplayDetector.DisplaySnapshot
        let plan: WindowMarginPlan
    }

    private let queue = DispatchQueue(label: "com.theralls.hourring.window-margin", qos: .userInitiated)
    private let logger = Logger(subsystem: "com.theralls.hourring", category: "window-margin")
    private var timer: DispatchSourceTimer?
    private var running = false
    /// Cached display geometry and margin plans computed on the main thread (never calling
    /// `NSScreen.screens` off-main).
    private var cachedDisplays: [DisplayEntry] = []
    /// Per-display fullscreen exit grace so exit-fullscreen animations settle before re-clamping.
    private var fullscreenGrace = FullscreenExitGrace()
    /// Last fullscreen display set delivered to `onFullscreenDisplaysChanged`.
    private var lastNotifiedFullscreen: Set<String> = []
    /// Invoked on the main thread whenever the set of fullscreen displays changes so
    /// `DisplayFrameOverlayController` hides and restores in lockstep with the guard.
    var onFullscreenDisplaysChanged: ((Set<String>) -> Void)?
    /// Per-window motion tracker used to distinguish instant moves (enforce after 1 quiet tick)
    /// from macOS Fill/Tile spring animations (wait until the ~650 ms spring finishes so we
    /// enforce once cleanly without getting overwritten by the animation completion callback).
    private var motionState: [CGWindowID: MotionState] = [:]
    /// True while the left mouse button is held, so the first tick after release records settled
    /// bounds before adjusting (avoiding fighting a post-drag macOS edge-tile animation).
    private var wasMouseDown = false
    /// Per-window backoff keyed on the exact bounds that resisted adjustment.
    private var backoffs: [CGWindowID: Backoff] = [:]
    private var observers: [NSObjectProtocol] = []

    private init() {}

    func start() {
        refreshScreensOnMain()
        installObserversOnMain()
        queue.async { [weak self] in
            guard let self, !self.running else { return }
            self.running = true
            self.motionState.removeAll()
            self.backoffs.removeAll()
            self.fullscreenGrace.reset()
            self.lastNotifiedFullscreen.removeAll()
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + .milliseconds(80),
                           repeating: .milliseconds(75),
                           leeway: .milliseconds(15))
            timer.setEventHandler { [weak self] in self?.poll() }
            self.timer = timer
            timer.resume()
            self.logger.info("window-margin guard started")
        }
    }

    func stop() {
        removeObserversOnMain()
        queue.async { [weak self] in
            guard let self else { return }
            self.running = false
            self.timer?.setEventHandler {}
            self.timer?.cancel()
            self.timer = nil
            self.motionState.removeAll()
            self.backoffs.removeAll()
            self.fullscreenGrace.reset()
            let hadFullscreen = !self.lastNotifiedFullscreen.isEmpty
            self.lastNotifiedFullscreen.removeAll()
            if hadFullscreen, let callback = self.onFullscreenDisplaysChanged {
                DispatchQueue.main.async { callback([]) }
            }
            self.logger.info("window-margin guard stopped")
        }
    }

    // MARK: - Main-thread screen & workspace observers

    private func refreshScreensOnMain() {
        let capture = { [weak self] in
            DesktopWallpaperRegistry.shared.reset()
            let snapshots = FullscreenDisplayDetector.displaySnapshots(for: NSScreen.screens)
            let entries = snapshots.map {
                DisplayEntry(snapshot: $0, plan: WindowMarginPlan(visibleFrame: $0.visibleFrameAX,
                                                                  policy: $0.marginPolicy))
            }
            self?.queue.async {
                self?.cachedDisplays = entries
                self?.motionState.removeAll()
                self?.backoffs.removeAll()
            }
        }
        if Thread.isMainThread {
            capture()
        } else {
            DispatchQueue.main.async(execute: capture)
        }
    }

    private func installObserversOnMain() {
        let install = { [weak self] in
            guard let self, self.observers.isEmpty else { return }
            let center = NotificationCenter.default
            let workspace = NSWorkspace.shared.notificationCenter
            self.observers.append(
                center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                   object: nil, queue: .main) { [weak self] _ in
                    self?.refreshScreensOnMain()
                }
            )
            self.observers.append(
                workspace.addObserver(forName: NSWorkspace.didWakeNotification,
                                      object: nil, queue: .main) { [weak self] _ in
                    self?.refreshScreensOnMain()
                    self?.queue.async { self?.backoffs.removeAll() }
                }
            )
            self.observers.append(
                workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                      object: nil, queue: .main) { [weak self] _ in
                    self?.queue.async {
                        self?.motionState.removeAll()
                        self?.backoffs.removeAll()
                    }
                }
            )
        }
        if Thread.isMainThread { install() } else { DispatchQueue.main.async(execute: install) }
    }

    private func removeObserversOnMain() {
        let remove = { [weak self] in
            guard let self else { return }
            for obs in self.observers {
                NotificationCenter.default.removeObserver(obs)
                NSWorkspace.shared.notificationCenter.removeObserver(obs)
            }
            self.observers.removeAll()
        }
        if Thread.isMainThread { remove() } else { DispatchQueue.main.async(execute: remove) }
    }

    // MARK: - Poll

    private func poll() {
        guard running, Self.isTrusted else { return }
        let displays = cachedDisplays
        guard !displays.isEmpty else { return }
        guard let entries = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly], kCGNullWindowID
        ) as? [[String: Any]] else { return }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let displaySnapshots = displays.map(\.snapshot)
        let liveFullscreen = FullscreenDisplayDetector.detectLive(
            displays: displaySnapshots,
            rawEntries: entries,
            ownPID: ownPID
        )
        let suppressedDisplays = fullscreenGrace.update(
            fullscreenKeys: liveFullscreen,
            now: ProcessInfo.processInfo.systemUptime
        )
        if liveFullscreen != lastNotifiedFullscreen {
            lastNotifiedFullscreen = liveFullscreen
            self.logger.info("fullscreen displays changed: \(liveFullscreen.sorted().joined(separator: ","), privacy: .public)")
            if let callback = onFullscreenDisplaysChanged {
                DispatchQueue.main.async { callback(liveFullscreen) }
            }
        }

        // Never fight a drag or resize while the user holds the mouse button.
        guard CGEventSource.buttonState(.combinedSessionState, button: .left) == false else {
            wasMouseDown = true
            return
        }

        // On the first tick after mouse release, record all current bounds and wait for any
        // macOS drag-to-edge tile animation to settle cleanly.
        if wasMouseDown {
            wasMouseDown = false
            motionState.removeAll()
            backoffs.removeAll()
            for entry in entries {
                guard let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0,
                      let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                      let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary else { continue }
                var bounds = CGRect.zero
                if CGRectMakeWithDictionaryRepresentation(boundsDictionary as CFDictionary, &bounds) {
                    motionState[CGWindowID(number)] = MotionState(bounds: bounds, stableTicks: 0, animated: false)
                }
            }
            return
        }

        let now = Date()
        let screenFrames = displaySnapshots.map(\.screenFrameAX)
        var seenIDs = Set<CGWindowID>()

        for entry in entries {
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            guard let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0,
                  alpha > 0,
                  let ownerPID = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pid_t(ownerPID) != ownPID,
                  !FullscreenDisplayDetector.ignoredOwners.contains(ownerName),
                  let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary else { continue }

            var bounds = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(boundsDictionary as CFDictionary, &bounds),
                  bounds.width >= WindowMarginPlan.minimumSide,
                  bounds.height >= WindowMarginPlan.minimumSide else { continue }

            let windowID = CGWindowID(number)
            seenIDs.insert(windowID)

            guard let matchedScreen = WindowMarginPlan.screen(containing: bounds, screens: screenFrames),
                  let displayEntry = displays.first(where: { $0.snapshot.screenFrameAX == matchedScreen }) else {
                continue
            }

            // Suspend all margin clamping on displays currently in full-screen mode (including
            // full-screen videos, native Full-Screen Spaces, Split View, and exit-settle grace)
            // or where display policy disables margins (e.g. landscape Screen Sharing Virtual Display).
            if !displayEntry.snapshot.marginPolicy.isEnabled
                || suppressedDisplays.contains(displayEntry.snapshot.key) {
                motionState[windowID] = nil
                backoffs[windowID] = nil
                continue
            }

            let plan = displayEntry.plan
            guard let target = plan.adjustedFrame(for: bounds) else {
                motionState[windowID] = MotionState(bounds: bounds, stableTicks: 4, animated: false)
                backoffs[windowID] = nil
                continue
            }

            // Distinguish instant placements (drag drop, third-party snap: enforce after 1 quiet
            // tick) from multi-frame OS spring animations (macOS Move & Resize / Fill / Tile: wait
            // 4 quiet ticks ~300 ms after pixel motion stops so the spring completion callback
            // finishes first and we enforce once with zero flicker).
            if let previous = motionState[windowID] {
                if !rectRoughlyEqual(previous.bounds, bounds, tolerance: 0.25) {
                    let isAnimating = previous.animated || previous.stableTicks < 2
                    motionState[windowID] = MotionState(bounds: bounds, stableTicks: 0, animated: isAnimating)
                    backoffs[windowID] = nil
                    continue
                }
                let nextStable = previous.stableTicks + 1
                let neededTicks = previous.animated ? 4 : 1
                if nextStable < neededTicks {
                    motionState[windowID] = MotionState(bounds: bounds,
                                                        stableTicks: nextStable,
                                                        animated: previous.animated)
                    continue
                }
                motionState[windowID] = MotionState(bounds: bounds, stableTicks: nextStable, animated: false)
            } else {
                // Observe any newly appeared window for at least 1 tick before adjusting so
                // newly created full-screen video windows (e.g. Safari WKFullScreenWindow) and
                // enter-fullscreen animations are never touched mid-creation.
                motionState[windowID] = MotionState(bounds: bounds, stableTicks: 0, animated: false)
                continue
            }

            let key = WindowKey(id: windowID, rect: bounds)
            if let existing = backoffs[windowID], existing.key == key {
                let wait = backoffInterval(attempts: existing.attempts)
                guard now.timeIntervalSince(existing.lastAttempt) >= wait else { continue }
                backoffs[windowID] = Backoff(key: key, lastAttempt: now, attempts: existing.attempts + 1)
            } else {
                // Bounds changed (or first time seeing violation): act immediately!
                backoffs[windowID] = Backoff(key: key, lastAttempt: now, attempts: 1)
            }

            adjust(pid: pid_t(ownerPID), windowID: windowID, bounds: bounds,
                   target: target, plan: plan, display: displayEntry.snapshot)
        }

        // Prune vanished windows.
        motionState = motionState.filter { seenIDs.contains($0.key) }
        backoffs = backoffs.filter { seenIDs.contains($0.key) }
    }

    private func backoffInterval(attempts: Int) -> TimeInterval {
        switch attempts {
        case ...1: return 0.25
        case 2: return 0.50
        case 3: return 1.50
        default: return 6.00
        }
    }

    private func rectRoughlyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance
            && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }

    // MARK: - Accessibility

    private func adjust(pid: pid_t, windowID: CGWindowID, bounds: CGRect,
                        target: CGRect, plan: WindowMarginPlan,
                        display: FullscreenDisplayDetector.DisplaySnapshot) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)

        // Never touch AXEnhancedUserInterface, AXMenuBar, or any window of an app that currently
        // has a native full-screen window on this display.
        if appHasFullScreenWindow(app: app, on: display) {
            return
        }

        let windows = matchingAXWindows(app: app, matching: bounds).filter { win in
            if let subrole = value(win, kAXSubroleAttribute) as? String,
               subrole != kAXStandardWindowSubrole {
                return false
            }
            if (value(win, "AXFullScreen") as? NSNumber)?.boolValue == true {
                return false
            }
            if (value(win, kAXMinimizedAttribute) as? NSNumber)?.boolValue == true {
                return false
            }
            return true
        }
        guard !windows.isEmpty else {
            logger.debug("no matching AX window for #\(windowID) pid=\(pid) bounds=\(bounds.debugDescription)")
            return
        }

        // Chromium / Electron apps can swallow or animate AX frame writes when
        // AXEnhancedUserInterface is enabled. Temporarily disabling it around the write (when
        // settable) makes Antigravity, VS Code, Chrome, and DSH snap cleanly.
        let enhancedWasOn = (value(app, "AXEnhancedUserInterface") as? NSNumber)?.boolValue == true
        var toggledEnhanced = false
        if enhancedWasOn, isAttributeSettable(app, "AXEnhancedUserInterface") {
            if AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) == .success {
                toggledEnhanced = true
            }
        }
        defer {
            if toggledEnhanced {
                _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
        }

        for window in windows {
            adjustWindow(window, app: app, pid: pid, windowID: windowID,
                         bounds: bounds, target: target, plan: plan, display: display)
        }
    }

    private func adjustWindow(_ window: AXUIElement, app: AXUIElement, pid: pid_t,
                              windowID: CGWindowID, bounds: CGRect,
                              target: CGRect, plan: WindowMarginPlan,
                              display: FullscreenDisplayDetector.DisplaySnapshot) {
        if let subrole = value(window, kAXSubroleAttribute) as? String,
           subrole != kAXStandardWindowSubrole {
            return
        }
        if let fullScreen = (value(window, "AXFullScreen") as? NSNumber)?.boolValue, fullScreen {
            return
        }
        if let minimized = (value(window, kAXMinimizedAttribute) as? NSNumber)?.boolValue, minimized {
            return
        }

        let currentBefore = frame(window) ?? bounds
        // Defense-in-depth: never clamp a window that expanded to cover the full display between
        // CGWindowList capture and Accessibility evaluation.
        if FullscreenDisplayDetector.covers(currentBefore, rect: display.screenFrameAX) {
            if display.barHeight >= FullscreenDisplayDetector.menuBarThreshold {
                return
            }
            let hasChrome = value(window, kAXCloseButtonAttribute) != nil
                || value(window, kAXMinimizeButtonAttribute) != nil
                || value(window, "AXFullScreenButton") != nil
                || value(window, kAXZoomButtonAttribute) != nil
            if !hasChrome {
                return
            }
        }
        let canMove = isAttributeSettable(window, kAXPositionAttribute)
        let canResize = isAttributeSettable(window, kAXSizeAttribute)
        // Recompute against the live AX frame (and resizability) in case another matching window
        // already moved, CG bounds differed slightly from AX bounds, or the window is fixed-size.
        guard let effectiveTarget = plan.adjustedFrame(for: currentBefore, canResize: canResize) else {
            return
        }

        let needsResize = abs(currentBefore.width - effectiveTarget.width) > 1
            || abs(currentBefore.height - effectiveTarget.height) > 1
        guard canMove || (needsResize && canResize) else { return }

        if !needsResize {
            // Pure nudge: only move position, never call setSize or Zoom/Center.
            _ = setPosition(window, effectiveTarget.origin)
            _ = waitForSafeFrame(window, plan: plan, maxSteps: 6, stepInterval: 0.012)
            logResult(windowID: windowID, target: effectiveTarget, actual: frame(window))
            return
        }

        // Pass 1: Size -> Position -> Size.
        // Shrinking width first breaks macOS horizontal Fill/Tile pins; setting position moves it
        // inside the safe origin; the second size write catches apps that clamp size until moved.
        applyFrame(window, target: effectiveTarget, canResize: canResize, canMove: canMove)
        if waitForSafeFrame(window, plan: plan, maxSteps: 10, stepInterval: 0.012) {
            logResult(windowID: windowID, target: effectiveTarget, actual: frame(window))
            return
        }

        // Pass 2: If the window is still outside the safe frame AND looks system-pinned (Fill or
        // full-height Left/Right tile), unpin via Window > Zoom (or Window > Center for
        // Electron/custom windows that ignore Zoom), then re-apply Size -> Position -> Size.
        let afterPass1 = frame(window) ?? currentBefore
        if plan.mayBeSystemPinned(currentBefore) || plan.mayBeSystemPinned(afterPass1) {
            if pressWindowMenuItem(app: app,
                                   identifiers: ["zoom", "performzoom:", "performzoom"],
                                   title: "Zoom") {
                waitForFrameChange(window, from: afterPass1, maxSteps: 20, stepInterval: 0.02)
                Thread.sleep(forTimeInterval: 0.10)
                applyFrame(window, target: effectiveTarget, canResize: canResize, canMove: canMove)
                if waitForSafeFrame(window, plan: plan, maxSteps: 12, stepInterval: 0.015) {
                    logResult(windowID: windowID, target: effectiveTarget, actual: frame(window))
                    return
                }
            }

            let afterZoom = frame(window) ?? afterPass1
            if pressWindowMenuItem(app: app,
                                   identifiers: ["_zoomcenter:", "center", "performcenter:"],
                                   title: "Center") {
                waitForFrameChange(window, from: afterZoom, maxSteps: 20, stepInterval: 0.02)
                Thread.sleep(forTimeInterval: 0.28)
                applyFrame(window, target: effectiveTarget, canResize: canResize, canMove: canMove)
                for _ in 0..<12 {
                    if let now = frame(window), plan.isWithinSafeFrame(now, tolerance: 2) {
                        logResult(windowID: windowID, target: effectiveTarget, actual: now)
                        return
                    }
                    _ = setPosition(window, effectiveTarget.origin)
                    if canResize { _ = setSize(window, effectiveTarget.size) }
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
        } else if canMove {
            // Non-pinned window whose app resisted resizing (e.g. minimum-size or fixed-size):
            // make sure it is at least nudged as far inside the safe frame as its size allows.
            if let current = frame(window), let safe = plan.safeFrame {
                let nudgedX = min(max(current.minX, safe.minX), max(safe.minX, safe.maxX - current.width))
                let nudgedY = min(max(current.minY, safe.minY), max(safe.minY, safe.maxY - current.height))
                _ = setPosition(window, CGPoint(x: nudgedX, y: nudgedY))
            }
        }

        logResult(windowID: windowID, target: effectiveTarget, actual: frame(window))
    }

    private func applyFrame(_ window: AXUIElement, target: CGRect,
                            canResize: Bool, canMove: Bool) {
        if canResize { _ = setSize(window, target.size) }
        if canMove { _ = setPosition(window, target.origin) }
        if canResize { _ = setSize(window, target.size) }
        if canMove { _ = setPosition(window, target.origin) }
    }

    private func waitForSafeFrame(_ window: AXUIElement, plan: WindowMarginPlan,
                                  maxSteps: Int, stepInterval: TimeInterval) -> Bool {
        for _ in 0..<maxSteps {
            if let current = frame(window), plan.isWithinSafeFrame(current, tolerance: 2) {
                return true
            }
            Thread.sleep(forTimeInterval: stepInterval)
        }
        return false
    }

    private func waitForFrameChange(_ window: AXUIElement, from before: CGRect,
                                    maxSteps: Int, stepInterval: TimeInterval) {
        for _ in 0..<maxSteps {
            if let now = frame(window), !rectRoughlyEqual(now, before, tolerance: 2) {
                return
            }
            Thread.sleep(forTimeInterval: stepInterval)
        }
    }

    private func logResult(windowID: CGWindowID, target: CGRect, actual: CGRect?) {
        if let actual {
            logger.info("adjusted #\(windowID) -> target=(\(Int(target.minX)),\(Int(target.minY)),\(Int(target.width))x\(Int(target.height))) actual=(\(Int(actual.minX)),\(Int(actual.minY)),\(Int(actual.width))x\(Int(actual.height)))")
        }
    }

    private func appHasFullScreenWindow(app: AXUIElement,
                                        on display: FullscreenDisplayDetector.DisplaySnapshot) -> Bool {
        var elements: [AXUIElement] = []
        if let array = value(app, kAXWindowsAttribute) as? NSArray {
            for raw in array where CFGetTypeID(raw as CFTypeRef) == AXUIElementGetTypeID() {
                elements.append(raw as! AXUIElement)
            }
        }
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let extra = value(app, attr),
               CFGetTypeID(extra as CFTypeRef) == AXUIElementGetTypeID() {
                let win = extra as! AXUIElement
                if !elements.contains(where: { CFEqual($0, win) }) {
                    elements.append(win)
                }
            }
        }
        for win in elements {
            guard (value(win, "AXFullScreen") as? NSNumber)?.boolValue == true else { continue }
            if let winFrame = frame(win) {
                let center = CGPoint(x: winFrame.midX, y: winFrame.midY)
                if display.screenFrameAX.contains(center) {
                    return true
                }
            } else {
                return true
            }
        }
        return false
    }

    /// Finds all standard, non-minimized AX windows of `app` matching `bounds`. Unlike the
    /// previous single-match check, stacked same-bounds windows (e.g., two filled or left-tiled
    /// windows in the same app) are all returned instead of silently skipped.
    private func matchingAXWindows(app: AXUIElement, matching bounds: CGRect) -> [AXUIElement] {
        guard let array = value(app, kAXWindowsAttribute) as? NSArray else { return [] }
        var matches: [AXUIElement] = []
        for element in array {
            guard CFGetTypeID(element as CFTypeRef) == AXUIElementGetTypeID() else { continue }
            let window = element as! AXUIElement
            guard let frame = frame(window) else { continue }
            if abs(frame.minX - bounds.minX) <= 6,
               abs(frame.minY - bounds.minY) <= 6,
               abs(frame.width - bounds.width) <= 6,
               abs(frame.height - bounds.height) <= 6 {
                matches.append(window)
            }
        }
        return matches
    }

    /// The app's Window menu. Found by the standard Zoom item so localized titles or a "Center"
    /// item in another menu cannot be mistaken for it.
    private func windowMenu(app: AXUIElement) -> AXUIElement? {
        guard let rawMenuBar = value(app, "AXMenuBar"),
              CFGetTypeID(rawMenuBar as CFTypeRef) == AXUIElementGetTypeID() else { return nil }
        let menuBar = rawMenuBar as! AXUIElement
        guard let rawMenuItems = value(menuBar, kAXChildrenAttribute) as? NSArray else { return nil }
        for rawMenuBarItem in rawMenuItems {
            guard CFGetTypeID(rawMenuBarItem as CFTypeRef) == AXUIElementGetTypeID() else { continue }
            let menuBarItem = rawMenuBarItem as! AXUIElement
            guard let rawMenus = value(menuBarItem, kAXChildrenAttribute) as? NSArray else { continue }
            for rawMenu in rawMenus {
                guard CFGetTypeID(rawMenu as CFTypeRef) == AXUIElementGetTypeID() else { continue }
                let menu = rawMenu as! AXUIElement
                guard let rawItems = value(menu, kAXChildrenAttribute) as? NSArray else { continue }
                for rawItem in rawItems {
                    guard CFGetTypeID(rawItem as CFTypeRef) == AXUIElementGetTypeID() else { continue }
                    let item = rawItem as! AXUIElement
                    if matchesWindowMenuItem(item,
                                             identifiers: ["zoom", "performzoom:", "performzoom"],
                                             title: "Zoom") {
                        return menu
                    }
                }
            }
        }
        return nil
    }

    private func pressWindowMenuItem(app: AXUIElement, identifiers: Set<String>, title: String) -> Bool {
        guard let menu = windowMenu(app: app) else { return false }
        guard let rawItems = value(menu, kAXChildrenAttribute) as? NSArray else { return false }
        for rawItem in rawItems {
            guard CFGetTypeID(rawItem as CFTypeRef) == AXUIElementGetTypeID() else { continue }
            let item = rawItem as! AXUIElement
            guard matchesWindowMenuItem(item, identifiers: identifiers, title: title) else { continue }
            return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
        }
        return false
    }

    private func matchesWindowMenuItem(_ item: AXUIElement, identifiers: Set<String>, title: String) -> Bool {
        let identifier = (value(item, "AXIdentifier") as? String)?.lowercased() ?? ""
        if identifiers.contains(identifier) { return true }
        return (value(item, kAXTitleAttribute) as? String) == title
    }

    private func frame(_ window: AXUIElement) -> CGRect? {
        guard let rawPosition = value(window, kAXPositionAttribute),
              let rawSize = value(window, kAXSizeAttribute),
              CFGetTypeID(rawPosition as CFTypeRef) == AXValueGetTypeID(),
              CFGetTypeID(rawSize as CFTypeRef) == AXValueGetTypeID() else { return nil }
        let position = rawPosition as! AXValue
        let size = rawSize as! AXValue
        var point = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point),
              AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }

    private func setSize(_ window: AXUIElement, _ size: CGSize) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) == .success
    }

    private func setPosition(_ window: AXUIElement, _ point: CGPoint) -> Bool {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
    }

    private func isAttributeSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success else {
            return false
        }
        return settable.boolValue
    }

    private func value(_ element: AXUIElement, _ attribute: String) -> Any? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }
}
#endif
