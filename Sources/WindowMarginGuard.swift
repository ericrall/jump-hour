#if !MAS_HELPER
import AppKit
import ApplicationServices
import CoreGraphics
import os

/// Continuously enforces 20 pt left, right, and bottom margins (top flush with the menu bar) on
/// all standard macOS windows across every display.
///
/// Built as a thin, non-blocking Accessibility shell over the pure `WindowMarginStateMachine`:
/// - Screen geometry and global left-mouse monitors run on the main thread (never calling
///   `NSScreen.screens` or `NSEvent` off-main).
/// - Zero blocking sleeps on the guard queue: every animation settle and multi-stage pure-AX
///   verification advances across non-blocking ticks so fullscreen detection and mouse tracking
///   never stall.
/// - Zero synthetic `Window` menu clicks (`Return to Previous Size` / `Zoom` / `Center`) and zero
///   menu-bar crawling: pure Accessibility geometry writes only.
/// - Strict geometry-keyed `.resisted` lock: ordinary webpage clicks and app switches NEVER reset
///   a resisted window; it stays untouched until its own bounds change by `> 2 pt` or display
///   geometry changes.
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

    private struct DisplayEntry {
        let snapshot: FullscreenDisplayDetector.DisplaySnapshot
        let plan: WindowMarginPlan
    }

    private let queue = DispatchQueue(label: "com.theralls.hourring.window-margin", qos: .userInitiated)
    private let logger = Logger(subsystem: "com.theralls.hourring", category: "window-margin")
    private var timer: DispatchSourceTimer?
    private var running = false

    /// Cached display geometry and margin plans computed on the main thread.
    private var cachedDisplays: [DisplayEntry] = []
    /// Pure per-window state machine (all mutations strictly confined to `queue`).
    private var stateMachine = WindowMarginStateMachine()
    /// Per-display fullscreen exit grace so exit-fullscreen animations settle before re-clamping.
    private var fullscreenGrace = FullscreenExitGrace()
    /// Last fullscreen display set delivered to `onFullscreenDisplaysChanged`.
    private var lastNotifiedFullscreen: Set<String> = []
    /// Cached PID of the frontmost application (used only for `unfill-toggle` eligibility; never
    /// clears `.resisted` state).
    private var frontmostPID: pid_t?
    /// Invoked on the main thread whenever the set of fullscreen displays changes so
    /// `DisplayFrameOverlayController` hides and restores in lockstep with the guard.
    var onFullscreenDisplaysChanged: ((Set<String>) -> Void)?

    /// Main-thread workspace/notification observers and global mouse monitor.
    private var observers: [NSObjectProtocol] = []
    private var mouseEventMonitor: Any?

    private init() {}

    func start() {
        refreshScreensOnMain()
        installObserversOnMain()
        queue.async { [weak self] in
            guard let self, !self.running else { return }
            self.running = true
            self.stateMachine.resetAll()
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
            self.stateMachine.resetAll()
            self.fullscreenGrace.reset()
            let hadFullscreen = !self.lastNotifiedFullscreen.isEmpty
            self.lastNotifiedFullscreen.removeAll()
            if hadFullscreen, let callback = self.onFullscreenDisplaysChanged {
                DispatchQueue.main.async { callback([]) }
            }
            self.logger.info("window-margin guard stopped")
        }
    }

    // MARK: - Main-thread screen, workspace, and global mouse observers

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
                self?.stateMachine.displayOrSpaceChanged()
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
            guard let self else { return }
            let initialFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
            self.queue.async { [weak self] in
                self?.frontmostPID = initialFront
            }

            if self.observers.isEmpty {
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
                    }
                )
                self.observers.append(
                    workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                          object: nil, queue: .main) { [weak self] _ in
                        self?.queue.async {
                            self?.stateMachine.displayOrSpaceChanged()
                        }
                    }
                )
                self.observers.append(
                    workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                          object: nil, queue: .main) { [weak self] note in
                        let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                            ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
                        self?.queue.async {
                            self?.frontmostPID = pid
                            if let pid {
                                self?.stateMachine.appActivated(pid: pid)
                            }
                        }
                    }
                )
            }

            if self.mouseEventMonitor == nil {
                self.mouseEventMonitor = NSEvent.addGlobalMonitorForEvents(
                    matching: [.leftMouseDown, .leftMouseUp]
                ) { [weak self] event in
                    let uptime = ProcessInfo.processInfo.systemUptime
                    switch event.type {
                    case .leftMouseDown:
                        self?.queue.async {
                            self?.stateMachine.mouseDown(at: uptime)
                        }
                    case .leftMouseUp:
                        let cursorX = CGEvent(source: nil)?.location.x
                        self?.queue.async {
                            self?.stateMachine.mouseUp(cursorX: cursorX, at: uptime)
                        }
                    default:
                        break
                    }
                }
            }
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
            if let monitor = self.mouseEventMonitor {
                NSEvent.removeMonitor(monitor)
                self.mouseEventMonitor = nil
            }
        }
        if Thread.isMainThread { remove() } else { DispatchQueue.main.async(execute: remove) }
    }

    // MARK: - Non-blocking poll tick

    private func poll() {
        guard running, Self.isTrusted else { return }
        let displays = cachedDisplays
        guard !displays.isEmpty else { return }
        guard let entries = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly], kCGNullWindowID
        ) as? [[String: Any]] else { return }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let displaySnapshots = displays.map(\.snapshot)
        let uptime = ProcessInfo.processInfo.systemUptime

        let liveFullscreen = FullscreenDisplayDetector.detectLive(
            displays: displaySnapshots,
            rawEntries: entries,
            ownPID: ownPID
        )
        let suppressedDisplays = fullscreenGrace.update(
            fullscreenKeys: liveFullscreen,
            now: uptime
        )
        if liveFullscreen != lastNotifiedFullscreen {
            let changedFullscreen = liveFullscreen.symmetricDifference(lastNotifiedFullscreen)
            lastNotifiedFullscreen = liveFullscreen
            stateMachine.fullscreenDisplaysChanged(changedDisplayKeys: changedFullscreen)
            self.logger.info("fullscreen displays changed: \(liveFullscreen.sorted().joined(separator: ","), privacy: .public)")
            if let callback = onFullscreenDisplaysChanged {
                DispatchQueue.main.async { callback(liveFullscreen) }
            }
        }

        // Live button-state safety fallback alongside NSEvent global monitors: never act while the
        // left mouse button is held, and synthesize release if a monitor event was missed (e.g.
        // secure input fields).
        let liveButtonDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
        if liveButtonDown {
            if !stateMachine.isMouseDown {
                stateMachine.mouseDown(at: uptime)
            }
            return
        } else if stateMachine.isMouseDown {
            stateMachine.mouseUp(cursorX: CGEvent(source: nil)?.location.x, at: uptime)
            return
        }

        let screenFrames = displaySnapshots.map(\.screenFrameAX)
        var displaysByKey: [String: DisplayEntry] = [:]
        var plansByKey: [String: WindowMarginPlan] = [:]
        for entry in displays {
            displaysByKey[entry.snapshot.key] = entry
            plansByKey[entry.snapshot.key] = entry.plan
        }

        var observed: [WindowMarginStateMachine.ObservedWindow] = []
        observed.reserveCapacity(entries.count)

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

            guard let matchedScreen = WindowMarginPlan.screen(containing: bounds, screens: screenFrames),
                  let displayEntry = displays.first(where: { $0.snapshot.screenFrameAX == matchedScreen }) else {
                continue
            }

            observed.append(WindowMarginStateMachine.ObservedWindow(
                id: CGWindowID(number),
                pid: pid_t(ownerPID),
                bounds: bounds,
                displayKey: displayEntry.snapshot.key
            ))
        }

        let previouslyResisted = Set(stateMachine.records.compactMap { id, rec -> CGWindowID? in
            if case .resisted = rec.phase { return id }
            return nil
        })

        let commands = stateMachine.step(
            windows: observed,
            plans: plansByKey,
            suppressedDisplays: suppressedDisplays,
            frontmostPID: frontmostPID,
            uptime: uptime
        )

        for command in commands {
            guard let displayEntry = displaysByKey[command.displayKey] else { continue }
            let report = execute(command, displayEntry: displayEntry)
            stateMachine.reportExecution(
                windowID: command.windowID,
                command: command,
                report: report,
                plan: displayEntry.plan,
                uptime: ProcessInfo.processInfo.systemUptime
            )
        }

        for (id, rec) in stateMachine.records {
            if case .resisted(let resistedFrame, _) = rec.phase, !previouslyResisted.contains(id) {
                logger.info("parked #\(id) as resisted at \(self.rectSummary(resistedFrame), privacy: .public)")
            }
        }
    }

    // MARK: - Pure Accessibility Command Execution (Non-Blocking, Zero Menu Pressing)

    private func execute(_ command: WindowMarginStateMachine.GuardCommand,
                         displayEntry: DisplayEntry) -> WindowMarginStateMachine.ExecutionReport {
        let app = AXUIElementCreateApplication(command.pid)
        AXUIElementSetMessagingTimeout(app, 0.25)

        // Never touch AXEnhancedUserInterface or any window of an app that currently has a native
        // full-screen window on this display.
        if appHasFullScreenWindow(app: app, on: displayEntry.snapshot) {
            return .skipped(reason: .fullscreenProtected, liveFrame: nil)
        }

        let windows = matchingAXWindows(app: app, matching: command.observedBounds).filter { win in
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
            logger.debug("no matching AX window for #\(command.windowID) pid=\(command.pid) bounds=\(command.observedBounds.debugDescription)")
            return .skipped(reason: .notStandardOrUnavailable, liveFrame: nil)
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

        var primaryReport: WindowMarginStateMachine.ExecutionReport?
        for window in windows {
            let report = executeOnWindow(window,
                                         app: app,
                                         command: command,
                                         displayEntry: displayEntry)
            if primaryReport == nil {
                primaryReport = report
            }
        }
        return primaryReport ?? .skipped(reason: .notStandardOrUnavailable, liveFrame: nil)
    }

    private func executeOnWindow(_ window: AXUIElement,
                                 app: AXUIElement,
                                 command: WindowMarginStateMachine.GuardCommand,
                                 displayEntry: DisplayEntry) -> WindowMarginStateMachine.ExecutionReport {
        let plan = displayEntry.plan
        let display = displayEntry.snapshot
        let currentBefore = frame(window) ?? command.observedBounds

        // Defense-in-depth: never clamp a window that expanded to cover the full display between
        // CGWindowList capture and Accessibility evaluation.
        if FullscreenDisplayDetector.covers(currentBefore, rect: display.screenFrameAX) {
            if display.barHeight >= FullscreenDisplayDetector.menuBarThreshold {
                return .skipped(reason: .fullscreenProtected, liveFrame: currentBefore)
            }
            let hasChrome = value(window, kAXCloseButtonAttribute) != nil
                || value(window, kAXMinimizeButtonAttribute) != nil
                || value(window, "AXFullScreenButton") != nil
                || value(window, kAXZoomButtonAttribute) != nil
            if !hasChrome {
                return .skipped(reason: .fullscreenProtected, liveFrame: currentBefore)
            }
        }

        let canMove = isAttributeSettable(window, kAXPositionAttribute)
        let canResize = isAttributeSettable(window, kAXSizeAttribute)

        switch command.kind {
        case .nudge(let plannedTarget):
            guard let liveTarget = plan.adjustedFrame(for: currentBefore, canResize: canResize) else {
                return .skipped(reason: .alreadySatisfied, liveFrame: currentBefore)
            }
            guard canMove else {
                return .skipped(reason: .nonResizable, liveFrame: currentBefore)
            }
            let target = (abs(liveTarget.width - currentBefore.width) <= 1
                          && abs(liveTarget.height - currentBefore.height) <= 1) ? liveTarget : plannedTarget
            _ = setPosition(window, target.origin, windowID: command.windowID)
            let after = frame(window)
            logResult(windowID: command.windowID, target: target, actual: after, via: command.kind.logLabel)
            return .issued(target: target, canMove: canMove, canResize: canResize, immediateFrame: after)

        case .applyFrame(let plannedTarget, let preferPositionFirst, let stageLabel):
            let target: CGRect
            if stageLabel == "direct" {
                guard let liveTarget = plan.adjustedFrame(for: currentBefore, canResize: canResize) else {
                    return .skipped(reason: .alreadySatisfied, liveFrame: currentBefore)
                }
                target = liveTarget
            } else {
                target = plannedTarget
            }
            let needsResize = abs(currentBefore.width - target.width) > 1
                || abs(currentBefore.height - target.height) > 1
            guard canMove || (needsResize && canResize) else {
                return .skipped(reason: .nonResizable, liveFrame: currentBefore)
            }
            if !needsResize {
                _ = setPosition(window, target.origin, windowID: command.windowID)
            } else if preferPositionFirst && canMove {
                // Freshly system-tiled window with horizontal offset: move origin off the tile
                // edge first so WindowManager untiles cleanly before final sizing.
                _ = setPosition(window, target.origin, windowID: command.windowID)
                if canResize { _ = setSize(window, target.size, windowID: command.windowID) }
                _ = setPosition(window, target.origin, windowID: command.windowID)
                if canResize { _ = setSize(window, target.size, windowID: command.windowID) }
                _ = setPosition(window, target.origin, windowID: command.windowID)
            } else {
                applyFrame(window, target: target, canResize: canResize, canMove: canMove, windowID: command.windowID)
            }
            let after = frame(window)
            logResult(windowID: command.windowID, target: target, actual: after, via: command.kind.logLabel)
            return .issued(target: target, canMove: canMove, canResize: canResize, immediateFrame: after)

        case .deepUnpinPrepare(let prepareTarget, _):
            guard canMove, canResize else {
                return .skipped(reason: .nonResizable, liveFrame: currentBefore)
            }
            _ = setPosition(window, prepareTarget.origin, windowID: command.windowID)
            _ = setSize(window, prepareTarget.size, windowID: command.windowID)
            _ = setPosition(window, prepareTarget.origin, windowID: command.windowID)
            let after = frame(window)
            logResult(windowID: command.windowID, target: prepareTarget, actual: after, via: command.kind.logLabel)
            return .issued(target: prepareTarget, canMove: canMove, canResize: canResize, immediateFrame: after)

        case .aspectScale(let scaledTarget, _, _):
            guard canMove, canResize else {
                return .skipped(reason: .nonResizable, liveFrame: currentBefore)
            }
            applyFrame(window, target: scaledTarget, canResize: canResize, canMove: canMove, windowID: command.windowID)
            let after = frame(window)
            logResult(windowID: command.windowID, target: scaledTarget, actual: after, via: command.kind.logLabel)
            return .issued(target: scaledTarget, canMove: canMove, canResize: canResize, immediateFrame: after)

        case .unfillApply(let restoreTarget, let intent, _):
            switch intent {
            case .drag:
                guard canMove else { return .skipped(reason: .nonResizable, liveFrame: currentBefore) }
            case .toggle:
                guard isAppFrontmost(app, pid: command.pid),
                      plan.isSystemFillFrame(currentBefore) else {
                    return .skipped(reason: .notFrontmostForToggle, liveFrame: currentBefore)
                }
            case .bounce:
                guard plan.isSystemFillFrame(currentBefore) else {
                    return .skipped(reason: .alreadySatisfied, liveFrame: currentBefore)
                }
            }
            if !canResize {
                // Non-resizable window cannot shrink: nudge cleanly back inside safeFrame instead.
                if canMove, let safeNudge = plan.adjustedFrame(for: currentBefore, canResize: false) {
                    _ = setPosition(window, safeNudge.origin, windowID: command.windowID)
                    let after = frame(window)
                    logResult(windowID: command.windowID, target: safeNudge, actual: after, via: "nudge(non-resizable)")
                    return .skipped(reason: .nonResizable, liveFrame: after)
                }
                return .skipped(reason: .nonResizable, liveFrame: currentBefore)
            }
            applyFrame(window, target: restoreTarget, canResize: canResize, canMove: canMove, windowID: command.windowID)
            let after = frame(window)
            logResult(windowID: command.windowID, target: restoreTarget, actual: after, via: command.kind.logLabel)
            return .issued(target: restoreTarget, canMove: canMove, canResize: canResize, immediateFrame: after)

        case .unfillDeepPrepare(let prepareTarget, _, _):
            guard canMove, canResize else {
                return .skipped(reason: .nonResizable, liveFrame: currentBefore)
            }
            _ = setPosition(window, prepareTarget.origin, windowID: command.windowID)
            _ = setSize(window, prepareTarget.size, windowID: command.windowID)
            _ = setPosition(window, prepareTarget.origin, windowID: command.windowID)
            let after = frame(window)
            logResult(windowID: command.windowID, target: prepareTarget, actual: after, via: command.kind.logLabel)
            return .issued(target: prepareTarget, canMove: canMove, canResize: canResize, immediateFrame: after)

        case .nudgeFallback(let nudgedTarget):
            guard canMove else {
                return .skipped(reason: .nonResizable, liveFrame: currentBefore)
            }
            _ = setPosition(window, nudgedTarget.origin, windowID: command.windowID)
            let after = frame(window)
            logResult(windowID: command.windowID, target: nudgedTarget, actual: after, via: command.kind.logLabel)
            return .issued(target: nudgedTarget, canMove: canMove, canResize: canResize, immediateFrame: after)
        }
    }

    private func applyFrame(_ window: AXUIElement,
                            target: CGRect,
                            canResize: Bool,
                            canMove: Bool,
                            windowID: CGWindowID) {
        if canResize { _ = setSize(window, target.size, windowID: windowID) }
        if canMove { _ = setPosition(window, target.origin, windowID: windowID) }
        if canResize { _ = setSize(window, target.size, windowID: windowID) }
        if canMove { _ = setPosition(window, target.origin, windowID: windowID) }
    }

    private func rectSummary(_ rect: CGRect?) -> String {
        guard let rect else { return "nil" }
        return "(\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width))x\(Int(rect.height)))"
    }

    private func logResult(windowID: CGWindowID, target: CGRect, actual: CGRect?, via: String) {
        if let actual {
            logger.info("adjusted #\(windowID) -> target=(\(Int(target.minX)),\(Int(target.minY)),\(Int(target.width))x\(Int(target.height))) actual=(\(Int(actual.minX)),\(Int(actual.minY)),\(Int(actual.width))x\(Int(actual.height))) via=\(via, privacy: .public)")
        }
    }

    private func isAppFrontmost(_ app: AXUIElement, pid: pid_t) -> Bool {
        if let axFrontmost = (value(app, kAXFrontmostAttribute) as? NSNumber)?.boolValue {
            return axFrontmost
        }
        return frontmostPID == pid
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

    /// Finds all standard, non-minimized AX windows of `app` matching `bounds`.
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

    @discardableResult
    private func setSize(_ window: AXUIElement, _ size: CGSize, windowID: CGWindowID) -> AXError {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return .failure }
        let err = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        if err != .success {
            logger.info("AX setSize failed #\(windowID) size=(\(Int(size.width))x\(Int(size.height))) err=\(err.rawValue)")
        }
        return err
    }

    @discardableResult
    private func setPosition(_ window: AXUIElement, _ point: CGPoint, windowID: CGWindowID) -> AXError {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return .failure }
        let err = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        if err != .success {
            logger.info("AX setPosition failed #\(windowID) origin=(\(Int(point.x)),\(Int(point.y))) err=\(err.rawValue)")
        }
        return err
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
