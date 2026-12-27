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
/// - Falls back to a non-menu vertical-snap nudge & aspect-ratio scale (Pass 1b) and frontmost
///   `Window` menu / `Move & Resize` submenu unpinning (`Return to Previous Size` → `Zoom` →
///   `Center`, Pass 2) only when macOS's Fill/Tile state refuses to unpin the window's height,
///   waiting for the OS spring animation to settle before re-applying and verifying `matchesTarget`.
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
        var pid: pid_t
        var lastAttempt: Date
        var attempts: Int
        var longBackoff: Bool = false
    }

    private struct UnpinRecord {
        var key: WindowKey
        var pid: pid_t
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

    private struct DisplayFrameRecord {
        let frame: CGRect
        let displayKey: String
    }

    private struct DragReleaseRecord {
        let startFrame: CGRect
        let startDisplayKey: String
        let dropCursorX: CGFloat?
        let releasedAt: TimeInterval
    }

    private struct SafeSettledRecord {
        let displayKey: String
        let settledAt: TimeInterval
    }

    private struct RecentUnfillRecord {
        let target: CGRect
        let displayKey: String
        let at: TimeInterval
    }

    private enum UnfillIntent {
        case drag(target: CGRect)
        case fillToggle(target: CGRect, isBounceReassert: Bool = false)

        var target: CGRect {
            switch self {
            case .drag(let target), .fillToggle(let target, _): return target
            }
        }

        var isBounceReassert: Bool {
            switch self {
            case .drag: return false
            case .fillToggle(_, let isBounce): return isBounce
            }
        }

        var label: String {
            switch self {
            case .drag: return "unfill-drag"
            case .fillToggle(_, false): return "unfill-toggle"
            case .fillToggle(_, true): return "unfill-bounce"
            }
        }
    }

    private struct MenuAction {
        let name: String
        let identifiers: Set<String>
        let titles: Set<String>
    }

    private struct MenuMarker {
        let key: String
        let identifiers: Set<String>
        let titles: Set<String>
        let requiresLeaf: Bool
        let titleIsAmbiguous: Bool
    }

    /// Pass 2 unpin actions in safest-first order:
    /// 1. `Return to Previous Size` (only enabled when tiled/filled)
    /// 2. `Zoom`
    /// 3. `Center` (found top-level or inside `Move & Resize`)
    private static let unpinActions: [MenuAction] = [
        MenuAction(
            name: "Return to Previous Size",
            identifiers: ["_zoomrestore:", "zoomrestore:", "returntoprevioussize"],
            titles: ["return to previous size"]
        ),
        MenuAction(
            name: "Zoom",
            identifiers: ["zoom", "performzoom:", "performzoom"],
            titles: ["zoom"]
        ),
        MenuAction(
            name: "Center",
            identifiers: ["_zoomcenter:", "zoomcenter:", "center", "performcenter:"],
            titles: ["center"]
        ),
    ]

    private static let windowMenuMarkers: [MenuMarker] = [
        MenuMarker(key: "zoom",
                   identifiers: ["zoom", "performzoom:", "performzoom"],
                   titles: ["zoom"],
                   requiresLeaf: true,
                   titleIsAmbiguous: false),
        MenuMarker(key: "moveAndResize",
                   identifiers: ["moveandresize", "move & resize", "_moveandresize", "windowmoveandresize"],
                   titles: ["move & resize"],
                   requiresLeaf: false,
                   titleIsAmbiguous: false),
        MenuMarker(key: "minimize",
                   identifiers: ["performminiaturize:", "miniaturize:", "minimize"],
                   titles: ["minimize"],
                   requiresLeaf: true,
                   titleIsAmbiguous: false),
        MenuMarker(key: "returnToPreviousSize",
                   identifiers: ["_zoomrestore:", "zoomrestore:", "returntoprevioussize"],
                   titles: ["return to previous size"],
                   requiresLeaf: true,
                   titleIsAmbiguous: false),
        MenuMarker(key: "fill",
                   identifiers: ["_zoomfill:", "zoomfill:", "performfill:"],
                   titles: ["fill"],
                   requiresLeaf: true,
                   titleIsAmbiguous: true),
        MenuMarker(key: "center",
                   identifiers: ["_zoomcenter:", "zoomcenter:", "performcenter:"],
                   titles: ["center"],
                   requiresLeaf: true,
                   titleIsAmbiguous: true),
    ]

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
    /// One-shot guard ensuring Pass 2 (frontmost menu unpin) runs at most once per stuck
    /// `(windowID, bounds)` until bounds change, the user drags/activates the app, the
    /// space/screens change, or the system wakes/stops.
    private var unpinAttempted: [CGWindowID: UnpinRecord] = [:]
    /// Cached PID of the frontmost application (updated on main from NSWorkspace notifications).
    private var frontmostPID: pid_t?
    /// Last frontmost standard window ID observed in CGWindowList (front-to-back) so in-app window
    /// switches (e.g. Cmd+`) immediately wake a previously deferred non-main window.
    private var lastFrontWindowID: CGWindowID?
    /// Last settled non-filled frame observed per window (used to restore pre-Fill size on
    /// titlebar drag-away or Fill toggle-off).
    private var lastNonFilledFrame: [CGWindowID: DisplayFrameRecord] = [:]
    /// Latest window bounds observed while the left mouse button was up, used to capture accurate
    /// pre-drag frames even when a fast drag starts between 75 ms poll ticks.
    private var lastMouseUpFrames: [CGWindowID: DisplayFrameRecord] = [:]
    /// Pre-drag window bounds snapshot captured on the rising edge of mouse-down.
    private var dragStartFrames: [CGWindowID: DisplayFrameRecord] = [:]
    /// Recently released drag snapshots consumed once each window settles after mouse-up.
    private var recentDragStart: [CGWindowID: DragReleaseRecord] = [:]
    /// Uptime since each window has been resting quietly at `safeFrame` (preserved across
    /// `wasMouseDown` so double-clicking a titlebar can trigger Fill toggle-off).
    private var safeSettledSince: [CGWindowID: SafeSettledRecord] = [:]
    /// Last uptime when `jump hour` itself clamped a window to `safeFrame`, preventing a ~0.5 s
    /// post-clamp macOS Fill bounce from falsely triggering Fill toggle-off.
    private var lastClampToSafeAt: [CGWindowID: TimeInterval] = [:]
    /// Short-lived (<= 1.0 s) memory of a just-completed un-fill target so a delayed macOS
    /// `WindowManager` Fill completion callback (~0.47 s later) re-asserts the un-fill instead of
    /// snapping back to `safeFrame`. Cleared immediately on any new mouse click.
    private var recentUnfillTarget: [CGWindowID: RecentUnfillRecord] = [:]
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
            self.unpinAttempted.removeAll()
            self.lastNonFilledFrame.removeAll()
            self.lastMouseUpFrames.removeAll()
            self.dragStartFrames.removeAll()
            self.recentDragStart.removeAll()
            self.safeSettledSince.removeAll()
            self.lastClampToSafeAt.removeAll()
            self.recentUnfillTarget.removeAll()
            self.lastFrontWindowID = nil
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
            self.unpinAttempted.removeAll()
            self.lastNonFilledFrame.removeAll()
            self.lastMouseUpFrames.removeAll()
            self.dragStartFrames.removeAll()
            self.recentDragStart.removeAll()
            self.safeSettledSince.removeAll()
            self.lastClampToSafeAt.removeAll()
            self.recentUnfillTarget.removeAll()
            self.lastFrontWindowID = nil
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
                self?.unpinAttempted.removeAll()
                self?.dragStartFrames.removeAll()
                self?.recentDragStart.removeAll()
                self?.safeSettledSince.removeAll()
                self?.lastClampToSafeAt.removeAll()
                self?.recentUnfillTarget.removeAll()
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
            let initialFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
            self.queue.async { [weak self] in
                self?.frontmostPID = initialFront
            }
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
                    self?.queue.async {
                        self?.backoffs.removeAll()
                        self?.unpinAttempted.removeAll()
                        self?.safeSettledSince.removeAll()
                        self?.recentDragStart.removeAll()
                        self?.recentUnfillTarget.removeAll()
                    }
                }
            )
            self.observers.append(
                workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                      object: nil, queue: .main) { [weak self] _ in
                    self?.queue.async {
                        self?.motionState.removeAll()
                        self?.backoffs.removeAll()
                        self?.unpinAttempted.removeAll()
                        self?.dragStartFrames.removeAll()
                        self?.recentDragStart.removeAll()
                        self?.safeSettledSince.removeAll()
                        self?.lastClampToSafeAt.removeAll()
                        self?.recentUnfillTarget.removeAll()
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
                            self?.backoffs = self?.backoffs.filter { $0.value.pid != pid } ?? [:]
                            self?.unpinAttempted = self?.unpinAttempted.filter { $0.value.pid != pid } ?? [:]
                        } else {
                            self?.backoffs.removeAll()
                            self?.unpinAttempted.removeAll()
                        }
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
        let uptime = ProcessInfo.processInfo.systemUptime
        let suppressedDisplays = fullscreenGrace.update(
            fullscreenKeys: liveFullscreen,
            now: uptime
        )
        if liveFullscreen != lastNotifiedFullscreen {
            let changedFullscreen = liveFullscreen.symmetricDifference(lastNotifiedFullscreen)
            lastNotifiedFullscreen = liveFullscreen
            if !changedFullscreen.isEmpty {
                // Reset quiet-safe dwell and recent unfill guards on any display entering or exiting fullscreen.
                safeSettledSince = safeSettledSince.filter { !changedFullscreen.contains($0.value.displayKey) }
                recentUnfillTarget = recentUnfillTarget.filter { !changedFullscreen.contains($0.value.displayKey) }
            }
            self.logger.info("fullscreen displays changed: \(liveFullscreen.sorted().joined(separator: ","), privacy: .public)")
            if let callback = onFullscreenDisplaysChanged {
                DispatchQueue.main.async { callback(liveFullscreen) }
            }
        }

        let screenFrames = displaySnapshots.map(\.screenFrameAX)

        // Never fight a drag or resize while the user holds the mouse button.
        guard CGEventSource.buttonState(.combinedSessionState, button: .left) == false else {
            if !wasMouseDown {
                wasMouseDown = true
                // Any new mouse click cancels post-unfill bounce re-assertion so an immediate
                // intentional re-Fill works right away.
                recentUnfillTarget.removeAll()
                // Snapshot pre-drag frames from the last mouse-up poll (so fast drags that start
                // between 75 ms ticks still remember their exact pre-drag safeFrame bounds),
                // filling in any newly appeared windows from the live CGWindowList.
                dragStartFrames = lastMouseUpFrames
                for entry in entries {
                    guard let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0,
                          let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                          let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary else { continue }
                    let windowID = CGWindowID(number)
                    if dragStartFrames[windowID] != nil { continue }
                    var bounds = CGRect.zero
                    if CGRectMakeWithDictionaryRepresentation(boundsDictionary as CFDictionary, &bounds),
                       let matchedScreen = WindowMarginPlan.screen(containing: bounds, screens: screenFrames),
                       let displayEntry = displays.first(where: { $0.snapshot.screenFrameAX == matchedScreen }) {
                        dragStartFrames[windowID] = DisplayFrameRecord(frame: bounds,
                                                                       displayKey: displayEntry.snapshot.key)
                    }
                }
            }
            return
        }

        // On the first tick after mouse release, record all current bounds and wait for any
        // macOS drag-to-edge tile animation to settle cleanly.
        if wasMouseDown {
            wasMouseDown = false
            let dropCursorX = CGEvent(source: nil)?.location.x
            recentDragStart.removeAll()
            for (windowID, startRecord) in dragStartFrames {
                recentDragStart[windowID] = DragReleaseRecord(
                    startFrame: startRecord.frame,
                    startDisplayKey: startRecord.displayKey,
                    dropCursorX: dropCursorX,
                    releasedAt: uptime
                )
            }
            dragStartFrames.removeAll()
            motionState.removeAll()
            backoffs.removeAll()
            unpinAttempted.removeAll()
            for entry in entries {
                guard let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0,
                      let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                      let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary else { continue }
                var bounds = CGRect.zero
                if CGRectMakeWithDictionaryRepresentation(boundsDictionary as CFDictionary, &bounds) {
                    let windowID = CGWindowID(number)
                    motionState[windowID] = MotionState(bounds: bounds, stableTicks: 0, animated: false)
                    if let matchedScreen = WindowMarginPlan.screen(containing: bounds, screens: screenFrames),
                       let displayEntry = displays.first(where: { $0.snapshot.screenFrameAX == matchedScreen }) {
                        lastMouseUpFrames[windowID] = DisplayFrameRecord(frame: bounds,
                                                                         displayKey: displayEntry.snapshot.key)
                    }
                }
            }
            return
        }

        let now = Date()
        var seenIDs = Set<CGWindowID>()
        var observedFrontWindowID: CGWindowID?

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
            if observedFrontWindowID == nil {
                observedFrontWindowID = windowID
                if windowID != lastFrontWindowID {
                    lastFrontWindowID = windowID
                    // A different window just came to the front (e.g. Cmd+` within an active app):
                    // wake its backoff immediately while keeping any completed menu-unpin record.
                    backoffs[windowID] = nil
                }
            }

            guard let matchedScreen = WindowMarginPlan.screen(containing: bounds, screens: screenFrames),
                  let displayEntry = displays.first(where: { $0.snapshot.screenFrameAX == matchedScreen }) else {
                continue
            }

            let displayKey = displayEntry.snapshot.key
            lastMouseUpFrames[windowID] = DisplayFrameRecord(frame: bounds, displayKey: displayKey)

            // Suspend all margin clamping on displays currently in full-screen mode (including
            // full-screen videos, native Full-Screen Spaces, Split View, and exit-settle grace)
            // or where display policy disables margins (e.g. landscape Screen Sharing Virtual Display).
            if !displayEntry.snapshot.marginPolicy.isEnabled
                || suppressedDisplays.contains(displayKey) {
                motionState[windowID] = nil
                backoffs[windowID] = nil
                unpinAttempted[windowID] = nil
                safeSettledSince[windowID] = nil
                recentDragStart[windowID] = nil
                recentUnfillTarget[windowID] = nil
                continue
            }

            let plan = displayEntry.plan
            guard let target = plan.adjustedFrame(for: bounds) else {
                motionState[windowID] = MotionState(bounds: bounds, stableTicks: 4, animated: false)
                backoffs[windowID] = nil
                unpinAttempted[windowID] = nil
                recentDragStart[windowID] = nil
                if plan.isFilledToSafeFrame(bounds) {
                    if safeSettledSince[windowID]?.displayKey != displayKey {
                        safeSettledSince[windowID] = SafeSettledRecord(displayKey: displayKey, settledAt: uptime)
                    }
                } else {
                    safeSettledSince[windowID] = nil
                    if plan.isNonFilledFrame(bounds) {
                        lastNonFilledFrame[windowID] = DisplayFrameRecord(frame: bounds, displayKey: displayKey)
                    }
                }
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
                    let newKey = WindowKey(id: windowID, rect: bounds)
                    if backoffs[windowID]?.key != newKey {
                        backoffs[windowID] = nil
                    }
                    if unpinAttempted[windowID]?.key != newKey {
                        unpinAttempted[windowID] = nil
                    }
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

            // Detect user un-fill gestures once the window has settled post-drag / post-animation:
            // - Gesture A: dragging a `safeFrame`-filled window's titlebar >= 32 pt away with
            //   unchanged size (<= 4 pt) on the same display.
            // - Gesture B: double-clicking the titlebar / pressing `Window > Fill` while quietly
            //   resting at `safeFrame` (>= 1.2 s, no recent clamp in 1.2 s), jumping to system Fill.
            let sameDisplayPreferred = (lastNonFilledFrame[windowID]?.displayKey == displayKey)
                ? lastNonFilledFrame[windowID]?.frame
                : nil
            var unfillIntent: UnfillIntent?
            if let drag = recentDragStart.removeValue(forKey: windowID),
               uptime - drag.releasedAt <= 1.5,
               drag.startDisplayKey == displayKey,
               let dragTarget = plan.dragUnfillTarget(dragStart: drag.startFrame,
                                                      afterDrag: bounds,
                                                      preferred: sameDisplayPreferred,
                                                      cursorX: drag.dropCursorX) {
                unfillIntent = .drag(target: dragTarget)
            } else if let settled = safeSettledSince[windowID],
                      settled.displayKey == displayKey {
                let safeSettledFor = uptime - settled.settledAt
                let sinceLastClamp = lastClampToSafeAt[windowID].map { uptime - $0 } ?? .infinity
                if let toggleTarget = plan.fillToggleUnfillTarget(current: bounds,
                                                                  safeSettledFor: safeSettledFor,
                                                                  sinceLastClamp: sinceLastClamp,
                                                                  preferred: sameDisplayPreferred) {
                    unfillIntent = .fillToggle(target: toggleTarget)
                }
            } else if let recent = recentUnfillTarget.removeValue(forKey: windowID),
                      recent.displayKey == displayKey,
                      let reassertTarget = plan.unfillBounceReassertTarget(current: bounds,
                                                                           recentUnfillTarget: recent.target,
                                                                           sinceUnfill: uptime - recent.at) {
                unfillIntent = .fillToggle(target: reassertTarget, isBounceReassert: true)
            }

            let key = WindowKey(id: windowID, rect: bounds)
            let ownerPidT = pid_t(ownerPID)
            var isRepeatAttempt = false
            if unfillIntent == nil, let existing = backoffs[windowID], existing.key == key {
                let wait = backoffInterval(attempts: existing.attempts, longBackoff: existing.longBackoff)
                guard now.timeIntervalSince(existing.lastAttempt) >= wait else { continue }
                isRepeatAttempt = true
                backoffs[windowID] = Backoff(key: key,
                                             pid: ownerPidT,
                                             lastAttempt: now,
                                             attempts: existing.attempts + 1,
                                             longBackoff: existing.longBackoff)
            } else {
                // Bounds changed, first time seeing violation, or explicit un-fill gesture: act now!
                backoffs[windowID] = Backoff(key: key, pid: ownerPidT, lastAttempt: now, attempts: 1, longBackoff: false)
            }

            adjust(pid: ownerPidT, windowID: windowID, bounds: bounds,
                   target: target, plan: plan, display: displayEntry.snapshot,
                   isRepeatAttempt: isRepeatAttempt, unfillIntent: unfillIntent)
        }

        // Prune vanished windows and expired drag snapshots so dictionaries never leak.
        motionState = motionState.filter { seenIDs.contains($0.key) }
        backoffs = backoffs.filter { seenIDs.contains($0.key) }
        unpinAttempted = unpinAttempted.filter { seenIDs.contains($0.key) }
        lastNonFilledFrame = lastNonFilledFrame.filter { seenIDs.contains($0.key) }
        lastMouseUpFrames = lastMouseUpFrames.filter { seenIDs.contains($0.key) }
        safeSettledSince = safeSettledSince.filter { seenIDs.contains($0.key) }
        lastClampToSafeAt = lastClampToSafeAt.filter { seenIDs.contains($0.key) }
        recentDragStart = recentDragStart.filter {
            seenIDs.contains($0.key) && (uptime - $0.value.releasedAt) <= 1.5
        }
        recentUnfillTarget = recentUnfillTarget.filter {
            seenIDs.contains($0.key) && (uptime - $0.value.at) <= WindowMarginPlan.unfillBounceGuardInterval
        }
    }

    private func backoffInterval(attempts: Int, longBackoff: Bool) -> TimeInterval {
        if longBackoff {
            return 60.0
        }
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
                        display: FullscreenDisplayDetector.DisplaySnapshot,
                        isRepeatAttempt: Bool,
                        unfillIntent: UnfillIntent?) {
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
                         bounds: bounds, target: target, plan: plan, display: display,
                         isRepeatAttempt: isRepeatAttempt, unfillIntent: unfillIntent)
        }
    }

    private func adjustWindow(_ window: AXUIElement, app: AXUIElement, pid: pid_t,
                              windowID: CGWindowID, bounds: CGRect,
                              target: CGRect, plan: WindowMarginPlan,
                              display: FullscreenDisplayDetector.DisplaySnapshot,
                              isRepeatAttempt: Bool,
                              unfillIntent: UnfillIntent?) {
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

        // Explicit un-fill path (titlebar drag-away from `safeFrame` or Fill toggle-off while
        // quietly settled at `safeFrame`). Requires a resizable window, and for Fill toggle-off
        // requires the app to be frontmost and the live AX frame to still be a system Fill.
        if let intent = unfillIntent, canResize {
            let allowIntent: Bool
            switch intent {
            case .drag:
                allowIntent = canMove
            case .fillToggle(_, let isBounce):
                allowIntent = (isBounce || isAppFrontmost(app, pid: pid)) && plan.isSystemFillFrame(currentBefore)
            }
            if allowIntent {
                applyUnfill(intent,
                            window: window,
                            app: app,
                            pid: pid,
                            windowID: windowID,
                            currentBefore: currentBefore,
                            plan: plan,
                            display: display,
                            canResize: canResize,
                            canMove: canMove)
                return
            }
        }

        // Recompute against the live AX frame (and resizability) in case another matching window
        // already moved, CG bounds differed slightly from AX bounds, or the window is fixed-size.
        guard let effectiveTarget = plan.adjustedFrame(for: currentBefore, canResize: canResize) else {
            unpinAttempted[windowID] = nil
            return
        }

        let targetIsSafeFill = plan.isFilledToSafeFrame(effectiveTarget)
        func recordClampIfSafeFill() {
            if targetIsSafeFill {
                lastClampToSafeAt[windowID] = ProcessInfo.processInfo.systemUptime
                safeSettledSince[windowID] = nil
            }
        }

        let needsResize = abs(currentBefore.width - effectiveTarget.width) > 1
            || abs(currentBefore.height - effectiveTarget.height) > 1
        guard canMove || (needsResize && canResize) else { return }

        if !needsResize {
            // Pure nudge: only move position, never call setSize or Zoom/Center.
            _ = setPosition(window, effectiveTarget.origin)
            if waitForSafeFrame(window, plan: plan, maxSteps: 6, stepInterval: 0.012) {
                unpinAttempted[windowID] = nil
                recordClampIfSafeFill()
            }
            logResult(windowID: windowID, target: effectiveTarget, actual: frame(window), via: "nudge")
            return
        }

        // Pass 1: Size -> Position -> Size.
        // Shrinking width first breaks macOS horizontal Fill/Tile pins; setting position moves it
        // inside the safe origin; the second size write catches apps that clamp size until moved.
        applyFrame(window, target: effectiveTarget, canResize: canResize, canMove: canMove)
        if waitForSafeFrame(window, plan: plan,
                            maxSteps: isRepeatAttempt ? 3 : 10,
                            stepInterval: 0.012) {
            unpinAttempted[windowID] = nil
            backoffs[windowID] = nil
            recordClampIfSafeFill()
            logResult(windowID: windowID, target: effectiveTarget, actual: frame(window), via: "pass1")
            return
        }

        // Pass 1b: Non-menu vertical-snap break & aspect-ratio scaling (works on background apps
        // and non-main windows without stealing focus). Skipped on repeated identical-bounds
        // retries once already tried for this geometry.
        let afterPass1 = frame(window) ?? currentBefore
        if !isRepeatAttempt, canMove, canResize, plan.mayBeSystemPinned(afterPass1) {
            let nudgedOrigin = CGPoint(x: effectiveTarget.minX, y: effectiveTarget.minY + 4)
            let shrunkWidth = max(WindowMarginPlan.minimumSide, effectiveTarget.width - 24)
            _ = setPosition(window, nudgedOrigin)
            _ = setSize(window, CGSize(width: shrunkWidth, height: effectiveTarget.height))
            Thread.sleep(forTimeInterval: 0.02)
            applyFrame(window, target: effectiveTarget, canResize: canResize, canMove: canMove)
            if waitForSafeFrame(window, plan: plan, maxSteps: 10, stepInterval: 0.012) {
                unpinAttempted[windowID] = nil
                backoffs[windowID] = nil
                recordClampIfSafeFill()
                logResult(windowID: windowID, target: effectiveTarget, actual: frame(window), via: "pass1b")
                return
            }
        }

        // Pass 1b-2: Aspect-ratio-locked window fallback (e.g. Device Hub iPhone bezel).
        // When height must shrink while width stayed unchanged, shrinking height alone lets AppKit
        // clamp height right back from width. Scale width proportionally to target height; if that
        // fails to bring height inside safeFrame, restore effectiveTarget width immediately.
        let afterWidthNudge = frame(window) ?? afterPass1
        if !isRepeatAttempt,
           canMove, canResize,
           abs(effectiveTarget.width - afterWidthNudge.width) <= 1,
           effectiveTarget.height < afterWidthNudge.height - 1,
           let safe = plan.safeFrame {
            let scaledW = floor(afterWidthNudge.width * effectiveTarget.height / afterWidthNudge.height)
            if scaledW >= WindowMarginPlan.minimumSide, scaledW < afterWidthNudge.width - 1 {
                let cx = min(max(effectiveTarget.minX, safe.minX), max(safe.minX, safe.maxX - scaledW))
                let cy = min(max(effectiveTarget.minY, safe.minY), max(safe.minY, safe.maxY - effectiveTarget.height))
                let scaledTarget = CGRect(x: cx, y: cy, width: scaledW, height: effectiveTarget.height)
                applyFrame(window, target: scaledTarget, canResize: canResize, canMove: canMove)
                if waitForSafeFrame(window, plan: plan, maxSteps: 8, stepInterval: 0.012,
                                    tolerance: WindowMarginPlan.satisfactionTolerance) {
                    if effectiveTarget.width >= safe.width - 2 {
                        // Full-width Fill window: check whether restoring full width stays safe
                        // (proving it wasn't aspect-locked); if height snaps back, keep scaled.
                        applyFrame(window, target: effectiveTarget, canResize: canResize, canMove: canMove)
                        if waitForSafeFrame(window, plan: plan, maxSteps: 6, stepInterval: 0.012,
                                            tolerance: WindowMarginPlan.satisfactionTolerance) {
                            unpinAttempted[windowID] = nil
                            backoffs[windowID] = nil
                            recordClampIfSafeFill()
                            logResult(windowID: windowID, target: effectiveTarget, actual: frame(window), via: "pass1b(aspect-restored)")
                            return
                        }
                        applyFrame(window, target: scaledTarget, canResize: canResize, canMove: canMove)
                        _ = waitForSafeFrame(window, plan: plan, maxSteps: 6, stepInterval: 0.012,
                                             tolerance: WindowMarginPlan.satisfactionTolerance)
                    }
                    unpinAttempted[windowID] = nil
                    backoffs[windowID] = nil
                    logResult(windowID: windowID, target: scaledTarget, actual: frame(window), via: "pass1b(aspect)")
                    return
                }
                if let partial = frame(window),
                   partial.height < afterWidthNudge.height - 2,
                   partial.height > effectiveTarget.height + WindowMarginPlan.satisfactionTolerance {
                    // Fixed titlebar/chrome left height slightly over target; tighten width once.
                    let tighterW = floor(partial.width * effectiveTarget.height / partial.height) - 2
                    if tighterW >= WindowMarginPlan.minimumSide, tighterW < partial.width - 1 {
                        let tcx = min(max(effectiveTarget.minX, safe.minX), max(safe.minX, safe.maxX - tighterW))
                        let tcy = min(max(effectiveTarget.minY, safe.minY), max(safe.minY, safe.maxY - effectiveTarget.height))
                        let tighterTarget = CGRect(x: tcx, y: tcy, width: tighterW, height: effectiveTarget.height)
                        applyFrame(window, target: tighterTarget, canResize: canResize, canMove: canMove)
                        if waitForSafeFrame(window, plan: plan, maxSteps: 8, stepInterval: 0.012,
                                            tolerance: WindowMarginPlan.satisfactionTolerance) {
                            unpinAttempted[windowID] = nil
                            backoffs[windowID] = nil
                            logResult(windowID: windowID, target: tighterTarget, actual: frame(window), via: "pass1b(aspect)")
                            return
                        }
                    }
                }
                // Never leave a non-aspect-locked vertically-pinned window narrowed.
                applyFrame(window, target: effectiveTarget, canResize: canResize, canMove: canMove)
                _ = waitForSafeFrame(window, plan: plan, maxSteps: 3, stepInterval: 0.012)
            }
        }

        // Pass 2: If the window is still outside the safe frame and vertically pinned across
        // visibleFrame (and the app is frontmost and `window` is main/focused or sole standard
        // window), unpin via Window menu / Move & Resize submenu (`Return to Previous Size` ->
        // `Zoom` -> `Center`), wait for the OS spring animation to settle, then verify
        // `matchesTarget`.
        let afterPass1b = frame(window) ?? afterWidthNudge
        let isPinned = plan.mayBeSystemPinned(currentBefore) || plan.mayBeSystemPinned(afterPass1b)
        if isPinned {
            let candidateKeys = [
                WindowKey(id: windowID, rect: bounds),
                WindowKey(id: windowID, rect: currentBefore),
                WindowKey(id: windowID, rect: afterPass1b),
            ]
            let menuAlreadyAttempted = unpinAttempted[windowID].map { candidateKeys.contains($0.key) } ?? false
            let frontmost = isAppFrontmost(app, pid: pid)

            if !frontmost {
                if canMove {
                    nudgeWithinSafeFrame(window, plan: plan)
                }
                let finalFrame = frame(window) ?? afterPass1b
                let finalKey = WindowKey(id: windowID, rect: finalFrame)
                // Do not set `unpinAttempted` while inactive so activating the app runs Pass 2.
                backoffs[windowID] = Backoff(key: finalKey, pid: pid, lastAttempt: Date(), attempts: 1, longBackoff: true)
                logResult(windowID: windowID, target: effectiveTarget, actual: finalFrame, via: "skip-unpin(not-frontmost)")
                return
            }

            if !menuAlreadyAttempted, isEligibleForWindowMenu(window, in: app) {
                let menu = windowMenu(app: app)
                logger.info("pass2 #\(windowID) frontmost=true menuFound=\(menu != nil)")
                if let menu {
                    for action in Self.unpinActions {
                        if tryMenuUnpinAction(action,
                                              window: window,
                                              windowID: windowID,
                                              windowMenu: menu,
                                              effectiveTarget: effectiveTarget,
                                              plan: plan,
                                              displayKey: display.key,
                                              canResize: canResize,
                                              canMove: canMove,
                                              requireNonFilled: false) {
                            unpinAttempted[windowID] = nil
                            backoffs[windowID] = nil
                            recordClampIfSafeFill()
                            logResult(windowID: windowID,
                                      target: effectiveTarget,
                                      actual: frame(window),
                                      via: "pass2(\(action.name))")
                            return
                        }
                    }
                }

                if canMove {
                    nudgeWithinSafeFrame(window, plan: plan)
                }
                let finalFrame = frame(window) ?? afterPass1b
                let finalKey = WindowKey(id: windowID, rect: finalFrame)
                if plan.isWithinSafeFrame(finalFrame, tolerance: 2) {
                    unpinAttempted[windowID] = nil
                    backoffs[windowID] = nil
                    recordClampIfSafeFill()
                } else {
                    unpinAttempted[windowID] = UnpinRecord(key: finalKey, pid: pid)
                    backoffs[windowID] = Backoff(key: finalKey, pid: pid, lastAttempt: Date(), attempts: 1, longBackoff: true)
                }
                logResult(windowID: windowID, target: effectiveTarget, actual: finalFrame, via: "pass2(exhausted)")
                return
            }

            if canMove {
                nudgeWithinSafeFrame(window, plan: plan)
            }
            let finalFrame = frame(window) ?? afterPass1b
            let finalKey = WindowKey(id: windowID, rect: finalFrame)
            backoffs[windowID] = Backoff(key: finalKey, pid: pid, lastAttempt: Date(), attempts: 1, longBackoff: true)
            let reason = menuAlreadyAttempted ? "skip-unpin(attempted)" : "skip-unpin(not-main)"
            logResult(windowID: windowID, target: effectiveTarget, actual: finalFrame, via: reason)
            return
        }

        if canMove {
            // Non-pinned window whose app resisted resizing (e.g. minimum-size or fixed-size):
            // make sure it is at least nudged as far inside the safe frame as its size allows.
            nudgeWithinSafeFrame(window, plan: plan)
        }

        logResult(windowID: windowID, target: effectiveTarget, actual: frame(window), via: "fallback")
    }

    /// Executes an explicit user un-fill gesture (titlebar drag-away or Fill toggle-off), verifying
    /// `plan.matchesTarget(now, target: restoreTarget)` across Pass 1 / Pass 1b / Pass 2 rather
    /// than exiting early on `isWithinSafeFrame` so macOS-pinned Electron apps also un-fill cleanly.
    private func applyUnfill(_ intent: UnfillIntent,
                             window: AXUIElement,
                             app: AXUIElement,
                             pid: pid_t,
                             windowID: CGWindowID,
                             currentBefore: CGRect,
                             plan: WindowMarginPlan,
                             display: FullscreenDisplayDetector.DisplaySnapshot,
                             canResize: Bool,
                             canMove: Bool) {
        let restoreTarget = intent.target
        safeSettledSince[windowID] = nil

        func finishSuccess(stage: String) {
            unpinAttempted[windowID] = nil
            backoffs[windowID] = nil
            safeSettledSince[windowID] = nil
            lastClampToSafeAt[windowID] = nil
            let actual = frame(window)
            if let actual, plan.isNonFilledFrame(actual) {
                lastNonFilledFrame[windowID] = DisplayFrameRecord(frame: actual, displayKey: display.key)
            }
            if !intent.isBounceReassert {
                let remembered = actual.flatMap { plan.isNonFilledFrame($0) ? $0 : nil } ?? restoreTarget
                recentUnfillTarget[windowID] = RecentUnfillRecord(
                    target: remembered,
                    displayKey: display.key,
                    at: ProcessInfo.processInfo.systemUptime
                )
            } else {
                recentUnfillTarget[windowID] = nil
            }
            logResult(windowID: windowID, target: restoreTarget, actual: actual, via: "\(intent.label)(\(stage))")
        }

        // Pass 1: direct applyFrame -> verify matchesTarget (never early-return on safeFrame!).
        applyFrame(window, target: restoreTarget, canResize: canResize, canMove: canMove)
        if waitForTargetFrame(window, target: restoreTarget, plan: plan, maxSteps: 10, stepInterval: 0.012) {
            finishSuccess(stage: "pass1")
            return
        }

        // Pass 1b: non-menu vertical-snap break targeting `restoreTarget`.
        let afterPass1 = frame(window) ?? currentBefore
        if canMove, canResize, plan.mayBeSystemPinned(afterPass1) {
            let nudgedOrigin = CGPoint(x: restoreTarget.minX,
                                       y: max(restoreTarget.minY, plan.visibleFrame.minY + 4))
            _ = setPosition(window, nudgedOrigin)
            _ = setSize(window, restoreTarget.size)
            Thread.sleep(forTimeInterval: 0.02)
            applyFrame(window, target: restoreTarget, canResize: canResize, canMove: canMove)
            if waitForTargetFrame(window, target: restoreTarget, plan: plan, maxSteps: 10, stepInterval: 0.012) {
                finishSuccess(stage: "pass1b")
                return
            }
        }

        // Pass 2: frontmost Window menu / Move & Resize unpinning targeting `restoreTarget`.
        let afterPass1b = frame(window) ?? afterPass1
        if isAppFrontmost(app, pid: pid),
           isEligibleForWindowMenu(window, in: app),
           let menu = windowMenu(app: app) {
            logger.info("pass2(\(intent.label, privacy: .public)) #\(windowID) frontmost=true menuFound=true")
            for action in Self.unpinActions {
                if tryMenuUnpinAction(action,
                                      window: window,
                                      windowID: windowID,
                                      windowMenu: menu,
                                      effectiveTarget: restoreTarget,
                                      plan: plan,
                                      displayKey: display.key,
                                      canResize: canResize,
                                      canMove: canMove,
                                      requireNonFilled: true) {
                    finishSuccess(stage: "pass2(\(action.name))")
                    return
                }
            }
        }

        let finalFrame = frame(window) ?? afterPass1b
        if plan.isNonFilledFrame(finalFrame) {
            finishSuccess(stage: "settled")
            return
        }
        if canMove {
            nudgeWithinSafeFrame(window, plan: plan)
        }
        logResult(windowID: windowID, target: restoreTarget, actual: frame(window), via: "\(intent.label)(fallback)")
    }

    private func nudgeWithinSafeFrame(_ window: AXUIElement, plan: WindowMarginPlan) {
        guard let current = frame(window), let safe = plan.safeFrame else { return }
        let vis = plan.visibleFrame
        let nudgedX: CGFloat
        if current.width > safe.width {
            // Oversized horizontally: clamp to visibleFrame so we never push the right edge
            // off-screen.
            nudgedX = min(max(current.minX, vis.minX), max(vis.minX, vis.maxX - current.width))
        } else {
            nudgedX = min(max(current.minX, safe.minX), max(safe.minX, safe.maxX - current.width))
        }
        let nudgedY: CGFloat
        if current.height > safe.height {
            // Oversized vertically: clamp to visibleFrame without pushing above the menu bar.
            nudgedY = min(max(current.minY, vis.minY), max(vis.minY, vis.maxY - current.height))
        } else {
            nudgedY = min(max(current.minY, safe.minY), max(safe.minY, safe.maxY - current.height))
        }
        if abs(nudgedX - current.minX) > 0.5 || abs(nudgedY - current.minY) > 0.5 {
            _ = setPosition(window, CGPoint(x: nudgedX, y: nudgedY))
        }
    }

    private func tryMenuUnpinAction(_ action: MenuAction,
                                    window: AXUIElement,
                                    windowID: CGWindowID,
                                    windowMenu: AXUIElement,
                                    effectiveTarget: CGRect,
                                    plan: WindowMarginPlan,
                                    displayKey: String,
                                    canResize: Bool,
                                    canMove: Bool,
                                    requireNonFilled: Bool) -> Bool {
        let beforeAction = frame(window) ?? effectiveTarget
        guard pressWindowMenuItem(menu: windowMenu,
                                  identifiers: action.identifiers,
                                  titles: action.titles) else {
            logger.debug("pass2 #\(windowID) action=\(action.name, privacy: .public) pressed=false")
            return false
        }

        let didChange = waitForFrameToSettle(window, from: beforeAction)
        let settledFrame = frame(window)
        if let settled = settledFrame,
           plan.isNonFilledFrame(settled),
           lastNonFilledFrame[windowID]?.displayKey != displayKey {
            // Capture the OS's real pre-Fill / centered size when we didn't have one yet.
            lastNonFilledFrame[windowID] = DisplayFrameRecord(frame: settled, displayKey: displayKey)
        }

        let succeeded = finishUnpinAction(window: window,
                                          didChange: didChange,
                                          settledFrame: settledFrame,
                                          effectiveTarget: effectiveTarget,
                                          plan: plan,
                                          canResize: canResize,
                                          canMove: canMove,
                                          requireNonFilled: requireNonFilled)
        logger.info("pass2 #\(windowID) action=\(action.name, privacy: .public) pressed=true didChange=\(didChange) settled=\(self.rectSummary(settledFrame), privacy: .public) actual=\(self.rectSummary(self.frame(window)), privacy: .public) ok=\(succeeded)")
        return succeeded
    }

    private func finishUnpinAction(window: AXUIElement,
                                   didChange: Bool,
                                   settledFrame: CGRect?,
                                   effectiveTarget: CGRect,
                                   plan: WindowMarginPlan,
                                   canResize: Bool,
                                   canMove: Bool,
                                   requireNonFilled: Bool) -> Bool {
        if !didChange {
            applyFrame(window, target: effectiveTarget, canResize: canResize, canMove: canMove)
            Thread.sleep(forTimeInterval: 0.04)
            if let now = frame(window), plan.matchesTarget(now, target: effectiveTarget) {
                return true
            }
            return false
        }

        var previousSafeFrame: CGRect?
        var identicalSafeCount = 0
        for _ in 0..<8 {
            applyFrame(window, target: effectiveTarget, canResize: canResize, canMove: canMove)
            Thread.sleep(forTimeInterval: 0.04)
            guard let now = frame(window) else { continue }
            if plan.matchesTarget(now, target: effectiveTarget) {
                return true
            }
            let acceptableSafe = plan.isWithinSafeFrame(now, tolerance: 2)
                && (!requireNonFilled || plan.isNonFilledFrame(now))
            if acceptableSafe {
                if let prev = previousSafeFrame, rectRoughlyEqual(now, prev, tolerance: 1) {
                    identicalSafeCount += 1
                    let movedFromSettled = settledFrame.map { !rectRoughlyEqual(now, $0, tolerance: 2) } ?? true
                    let requiredIdentical = movedFromSettled ? 2 : 4
                    if identicalSafeCount >= requiredIdentical {
                        return true
                    }
                } else {
                    previousSafeFrame = now
                    identicalSafeCount = 1
                }
            } else {
                previousSafeFrame = nil
                identicalSafeCount = 0
            }
        }
        return false
    }

    private func applyFrame(_ window: AXUIElement, target: CGRect,
                            canResize: Bool, canMove: Bool) {
        if canResize { _ = setSize(window, target.size) }
        if canMove { _ = setPosition(window, target.origin) }
        if canResize { _ = setSize(window, target.size) }
        if canMove { _ = setPosition(window, target.origin) }
    }

    private func waitForSafeFrame(_ window: AXUIElement, plan: WindowMarginPlan,
                                  maxSteps: Int, stepInterval: TimeInterval,
                                  tolerance: CGFloat = 2) -> Bool {
        for _ in 0..<maxSteps {
            if let current = frame(window), plan.isWithinSafeFrame(current, tolerance: tolerance) {
                return true
            }
            Thread.sleep(forTimeInterval: stepInterval)
        }
        return false
    }

    private func waitForTargetFrame(_ window: AXUIElement, target: CGRect, plan: WindowMarginPlan,
                                    maxSteps: Int, stepInterval: TimeInterval) -> Bool {
        for _ in 0..<maxSteps {
            if let current = frame(window), plan.matchesTarget(current, target: target) {
                return true
            }
            Thread.sleep(forTimeInterval: stepInterval)
        }
        return false
    }

    /// Waits for a menu-triggered unpin animation to start changing from `before`, then waits for
    /// 3 consecutive identical frames ~25 ms apart (bounded to ~780 ms total).
    /// Returns `true` if the frame changed from `before`, or `false` if it stayed unchanged past
    /// the start window (~250 ms).
    @discardableResult
    private func waitForFrameToSettle(_ window: AXUIElement,
                                      from before: CGRect,
                                      stepInterval: TimeInterval = 0.025,
                                      startTimeout: TimeInterval = 0.25,
                                      maxDuration: TimeInterval = 0.78,
                                      requiredStableSamples: Int = 3) -> Bool {
        let start = ProcessInfo.processInfo.systemUptime
        var sawChange = false
        var lastFrame = before
        var stableSamples = 0

        while true {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            if let now = frame(window) {
                if !sawChange {
                    if !rectRoughlyEqual(now, before, tolerance: 2) {
                        sawChange = true
                        lastFrame = now
                        stableSamples = 1
                    } else if elapsed >= startTimeout {
                        return false
                    }
                } else {
                    if rectRoughlyEqual(now, lastFrame, tolerance: 0.5) {
                        stableSamples += 1
                        if stableSamples >= requiredStableSamples {
                            return true
                        }
                    } else {
                        lastFrame = now
                        stableSamples = 1
                    }
                }
            } else if !sawChange && elapsed >= startTimeout {
                return false
            }

            if elapsed >= maxDuration {
                return sawChange
            }
            Thread.sleep(forTimeInterval: stepInterval)
        }
    }

    private func rectSummary(_ rect: CGRect?) -> String {
        guard let rect else { return "nil" }
        return "(\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width))x\(Int(rect.height)))"
    }

    private func logResult(windowID: CGWindowID, target: CGRect, actual: CGRect?, via: String? = nil) {
        if let actual {
            let suffix = via.map { " via=\($0)" } ?? ""
            logger.info("adjusted #\(windowID) -> target=(\(Int(target.minX)),\(Int(target.minY)),\(Int(target.width))x\(Int(target.height))) actual=(\(Int(actual.minX)),\(Int(actual.minY)),\(Int(actual.width))x\(Int(actual.height)))\(suffix, privacy: .public)")
        }
    }

    private func isAppFrontmost(_ app: AXUIElement, pid: pid_t) -> Bool {
        if let axFrontmost = (value(app, kAXFrontmostAttribute) as? NSNumber)?.boolValue {
            return axFrontmost
        }
        return frontmostPID == pid
    }

    /// App-level Window menu actions always act on the app's main/focused window. Only invoke them
    /// when `window` is that target window (or the app has only a single standard window) so
    /// multi-window apps never apply Zoom/Center to the wrong window.
    private func isEligibleForWindowMenu(_ window: AXUIElement, in app: AXUIElement) -> Bool {
        for attr in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            if let rawTarget = value(app, attr),
               CFGetTypeID(rawTarget as CFTypeRef) == AXUIElementGetTypeID(),
               CFEqual(rawTarget as! AXUIElement, window) {
                return true
            }
        }
        guard let array = value(app, kAXWindowsAttribute) as? NSArray else { return false }
        var standardCount = 0
        for raw in array {
            guard CFGetTypeID(raw as CFTypeRef) == AXUIElementGetTypeID() else { continue }
            let candidate = raw as! AXUIElement
            if let subrole = value(candidate, kAXSubroleAttribute) as? String,
               subrole != kAXStandardWindowSubrole {
                continue
            }
            if (value(candidate, kAXMinimizedAttribute) as? NSNumber)?.boolValue == true {
                continue
            }
            if let candidateFrame = frame(candidate),
               candidateFrame.width <= 0 || candidateFrame.height <= 0 {
                continue
            }
            standardCount += 1
            if standardCount > 1 {
                return false
            }
        }
        return standardCount == 1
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

    /// The app's Window menu. Evaluates menu bar items titled `"Window"` first (lazily opening only
    /// that menu's children and short-circuiting immediately on score >= 2) so slow dynamic menus
    /// like `Device` / `Bookmarks` / `History` are never walked. Falls back to scoring other menus
    /// and bounded depth-2 submenu traversal for localized or unusual apps.
    private func windowMenu(app: AXUIElement) -> AXUIElement? {
        guard let rawMenuBar = value(app, "AXMenuBar"),
              CFGetTypeID(rawMenuBar as CFTypeRef) == AXUIElementGetTypeID() else { return nil }
        let menuBar = rawMenuBar as! AXUIElement
        guard let rawMenuItems = value(menuBar, kAXChildrenAttribute) as? NSArray else { return nil }

        var windowTitledItems: [AXUIElement] = []
        var otherBarItems: [AXUIElement] = []
        for rawMenuBarItem in rawMenuItems {
            guard CFGetTypeID(rawMenuBarItem as CFTypeRef) == AXUIElementGetTypeID() else { continue }
            let menuBarItem = rawMenuBarItem as! AXUIElement
            if normalizedTitle(menuBarItem) == "window" {
                windowTitledItems.append(menuBarItem)
            } else {
                otherBarItems.append(menuBarItem)
            }
        }

        let orderedBarItems: [(item: AXUIElement, isTitledWindow: Bool)] =
            windowTitledItems.map { ($0, true) } + otherBarItems.map { ($0, false) }

        // Phase 1: fast shallow scan (direct children only), lazily resolving each menu bar item's
        // AXMenu and short-circuiting as soon as a confident match (score >= 2) is found.
        var resolvedCandidates: [(menu: AXUIElement, isTitledWindow: Bool)] = []
        var bestDirect: (menu: AXUIElement, score: Int)?
        for barEntry in orderedBarItems {
            guard let rawMenus = value(barEntry.item, kAXChildrenAttribute) as? NSArray else { continue }
            for rawMenu in rawMenus {
                guard CFGetTypeID(rawMenu as CFTypeRef) == AXUIElementGetTypeID() else { continue }
                let menu = rawMenu as! AXUIElement
                guard (value(menu, kAXRoleAttribute) as? String) == kAXMenuRole else { continue }
                resolvedCandidates.append((menu: menu, isTitledWindow: barEntry.isTitledWindow))
                let score = windowMenuScore(menu: menu,
                                            isTitledWindow: barEntry.isTitledWindow,
                                            maxDepth: 0)
                if score >= 2 {
                    return menu
                }
                if score > (bestDirect?.score ?? 0) {
                    bestDirect = (menu, score)
                }
            }
        }

        // Phase 2: bounded recursive scan up to depth 2 for apps/locales whose Window markers live
        // inside submenus (e.g., localized Move & Resize).
        var bestDeep = bestDirect
        for candidate in resolvedCandidates {
            let score = windowMenuScore(menu: candidate.menu,
                                        isTitledWindow: candidate.isTitledWindow,
                                        maxDepth: 2)
            if score >= 2 {
                return candidate.menu
            }
            if score > (bestDeep?.score ?? 0) {
                bestDeep = (candidate.menu, score)
            }
        }
        return bestDeep?.menu
    }

    private func windowMenuScore(menu: AXUIElement, isTitledWindow: Bool, maxDepth: Int) -> Int {
        var strongMarkers = Set<String>()
        var ambiguousTitleMarkers = Set<String>()
        var frontier: [(menu: AXUIElement, depth: Int)] = [(menu, 0)]
        var visitedNodes = 0
        let maxVisitedNodes = 120

        while !frontier.isEmpty {
            let (currentMenu, depth) = frontier.removeFirst()
            guard let rawItems = value(currentMenu, kAXChildrenAttribute) as? NSArray else { continue }
            var childMenus: [AXUIElement] = []

            for rawItem in rawItems {
                visitedNodes += 1
                if visitedNodes > maxVisitedNodes { break }
                guard CFGetTypeID(rawItem as CFTypeRef) == AXUIElementGetTypeID() else { continue }
                let item = rawItem as! AXUIElement
                let id = normalizedIdentifier(item)
                let title = normalizedTitle(item)

                var cachedSubmenus: [AXUIElement]?
                func itemSubmenus() -> [AXUIElement] {
                    if let cached = cachedSubmenus { return cached }
                    let resolved = submenus(of: item)
                    cachedSubmenus = resolved
                    return resolved
                }

                for marker in Self.windowMenuMarkers {
                    let matchedID = !id.isEmpty && marker.identifiers.contains(id)
                    let matchedTitle = !title.isEmpty && marker.titles.contains(title)
                    guard matchedID || matchedTitle else { continue }
                    if marker.requiresLeaf && !itemSubmenus().isEmpty { continue }
                    if matchedID || !marker.titleIsAmbiguous || isTitledWindow {
                        strongMarkers.insert(marker.key)
                    } else {
                        ambiguousTitleMarkers.insert(marker.key)
                    }
                }

                if depth < maxDepth {
                    childMenus.append(contentsOf: itemSubmenus())
                }
            }

            if visitedNodes > maxVisitedNodes { break }
            for submenu in childMenus {
                frontier.append((submenu, depth + 1))
            }
        }

        // Ignore ambiguous title-only matches (like Format > Center) unless the menu also contains a
        // strong Window marker or is titled "Window".
        guard !strongMarkers.isEmpty else { return 0 }
        let totalMarkers = strongMarkers.union(ambiguousTitleMarkers).count
        return totalMarkers + (isTitledWindow ? 2 : 0)
    }

    private func pressWindowMenuItem(menu: AXUIElement,
                                     identifiers: Set<String>,
                                     titles: Set<String>) -> Bool {
        guard let item = findEnabledMenuItem(inMenu: menu,
                                             identifiers: identifiers,
                                             titles: titles,
                                             maxDepth: 3) else {
            return false
        }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    private func findEnabledMenuItem(inMenu menu: AXUIElement,
                                     identifiers: Set<String>,
                                     titles: Set<String>,
                                     maxDepth: Int) -> AXUIElement? {
        var frontier: [(menu: AXUIElement, depth: Int)] = [(menu, 0)]
        var visitedNodes = 0
        let maxVisitedNodes = 250

        while !frontier.isEmpty {
            let (currentMenu, depth) = frontier.removeFirst()
            guard let rawItems = value(currentMenu, kAXChildrenAttribute) as? NSArray else { continue }
            var childMenus: [AXUIElement] = []

            for rawItem in rawItems {
                visitedNodes += 1
                if visitedNodes > maxVisitedNodes { return nil }
                guard CFGetTypeID(rawItem as CFTypeRef) == AXUIElementGetTypeID() else { continue }
                let item = rawItem as! AXUIElement
                guard isMenuItemEnabled(item) else { continue }

                var cachedSubmenus: [AXUIElement]?
                func itemSubmenus() -> [AXUIElement] {
                    if let cached = cachedSubmenus { return cached }
                    let resolved = submenus(of: item)
                    cachedSubmenus = resolved
                    return resolved
                }

                if matchesWindowMenuItem(item, identifiers: identifiers, titles: titles),
                   itemSubmenus().isEmpty {
                    return item
                }

                if depth < maxDepth {
                    childMenus.append(contentsOf: itemSubmenus())
                }
            }

            for submenu in childMenus {
                frontier.append((submenu, depth + 1))
            }
        }
        return nil
    }

    private func submenus(of menuItem: AXUIElement) -> [AXUIElement] {
        guard let rawChildren = value(menuItem, kAXChildrenAttribute) as? NSArray else { return [] }
        var menus: [AXUIElement] = []
        for rawChild in rawChildren {
            guard CFGetTypeID(rawChild as CFTypeRef) == AXUIElementGetTypeID() else { continue }
            let child = rawChild as! AXUIElement
            if (value(child, kAXRoleAttribute) as? String) == kAXMenuRole {
                menus.append(child)
            }
        }
        return menus
    }

    private func isMenuItemEnabled(_ item: AXUIElement) -> Bool {
        (value(item, kAXEnabledAttribute) as? NSNumber)?.boolValue ?? true
    }

    private func normalizedIdentifier(_ item: AXUIElement) -> String {
        (value(item, "AXIdentifier") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
    }

    private func normalizedTitle(_ item: AXUIElement) -> String {
        (value(item, kAXTitleAttribute) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
    }

    private func matchesWindowMenuItem(_ item: AXUIElement,
                                       identifiers: Set<String>,
                                       titles: Set<String>) -> Bool {
        let identifier = normalizedIdentifier(item)
        if !identifier.isEmpty, identifiers.contains(identifier) { return true }
        let title = normalizedTitle(item)
        return !title.isEmpty && titles.contains(title)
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
