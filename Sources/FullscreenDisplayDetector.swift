import AppKit
import CoreGraphics
import Foundation
#if !MAS_HELPER
import ApplicationServices
#endif

/// Pure geometry and multi-signal classifier for detecting displays currently in full-screen mode
/// — including native macOS Full-Screen Spaces, Split View, browser HTML5 full-screen videos,
/// standalone players (QuickTime, IINA, VLC, mpv), presentations, and full-screen games.
///
/// Shared by `WindowMarginGuard` (in both the direct app and `clock-helper`) and
/// `DisplayFrameOverlayController` so margin clamping and the 20 pt display frame always suspend
/// and resume together per display.
enum FullscreenDisplayDetector {
    /// Geometry snapshot of one display in CoreGraphics / Accessibility coordinates
    /// (origin at the top-left of the primary display, y increasing downward).
    struct DisplaySnapshot: Equatable {
        let key: String
        let screenFrameAX: CGRect
        let visibleFrameAX: CGRect

        /// Measured menu-bar height on this display (`0` when globally auto-hidden).
        var barHeight: CGFloat {
            max(0, visibleFrameAX.minY - screenFrameAX.minY)
        }
    }

    /// Lightweight snapshot of one on-screen `CGWindowListCopyWindowInfo` entry.
    struct WindowSnapshot: Equatable {
        let windowID: CGWindowID
        let ownerPID: pid_t
        let ownerName: String
        let layer: Int
        let alpha: Double
        let boundsAX: CGRect
    }

    /// Accessibility traits queried lazily only for full-frame candidate windows.
    struct WindowAXTraits: Equatable {
        let isAXFullScreen: Bool
        let hasStandardChrome: Bool
    }

    /// Tolerance in points when comparing window bounds against a display rect.
    static let boundsTolerance: CGFloat = 2

    /// Minimum menu-bar thickness that separates a full-display window (`y = screen.minY`)
    /// from a normal desktop Fill window (`y = visible.minY`).
    static let menuBarThreshold: CGFloat = 4

    /// Minimum opacity for a full-display cover window to count as a real fullscreen surface
    /// rather than a translucent screen dimmer / tint overlay.
    static let minimumOpaqueAlpha: Double = 0.9

    /// System and own-app processes whose windows must never be mistaken for a fullscreen app.
    static let ignoredOwners: Set<String> = [
        "Window Server",
        "Dock",
        "Wallpaper",
        "WindowManager",
        "Control Center",
        "ControlCenter",
        "Notification Center",
        "NotificationCenter",
        "MenuBarAgent",
        "Spotlight",
        "Siri",
        "Screenshot",
        "Screen Shot",
        "SystemUIServer",
        "OSDUIHelper",
        "TextInputMenuAgent",
        "TextInputSwitcher",
        "AccessibilityVisualsAgent",
        "loginwindow",
        "jump hour",
        "jump hour clock helper",
    ]

    /// Whether `windowBoundsAX` covers `targetRectAX` on all four edges within `tolerance`.
    static func covers(_ windowBoundsAX: CGRect,
                       rect targetRectAX: CGRect,
                       tolerance: CGFloat = boundsTolerance) -> Bool {
        guard !targetRectAX.isEmpty else { return false }
        return windowBoundsAX.minX <= targetRectAX.minX + tolerance
            && windowBoundsAX.minY <= targetRectAX.minY + tolerance
            && windowBoundsAX.maxX >= targetRectAX.maxX - tolerance
            && windowBoundsAX.maxY >= targetRectAX.maxY - tolerance
    }

    /// Whether a `layer == 0` window on `display` spans enough of the screen to warrant a
    /// lazy Accessibility check (`AXFullScreen` / borderless chrome). Normal desktop windows
    /// already kept 20 pt above the bottom edge return `false`, keeping idle AX overhead at zero.
    static func isAXCandidate(windowBoundsAX: CGRect, on display: DisplaySnapshot) -> Bool {
        if covers(windowBoundsAX, rect: display.screenFrameAX) {
            return true
        }
        let visible = display.visibleFrameAX
        guard visible.width > 0, visible.height > 0 else { return false }
        let touchesBottom = windowBoundsAX.maxY >= visible.maxY - 4
        // Allow up to 64 pt below `visible.minY` for native fullscreen windows whose content
        // sits beneath both a persistent menu bar (e.g. "Automatically hide and show the menu bar:
        // Never") and a floating titlebar.
        let nearTopBand = windowBoundsAX.minY <= visible.minY + 64
        let spansHeight = windowBoundsAX.height >= visible.height * 0.80
        let substantialWidth = windowBoundsAX.width >= visible.width * 0.25
        let mostlyOnDisplay = windowBoundsAX.intersection(display.screenFrameAX).width
            >= windowBoundsAX.width * 0.5
        return nearTopBand && touchesBottom && spansHeight && substantialWidth && mostlyOnDisplay
    }

    /// Pure per-display fullscreen detection over window, Space, and menu-bar snapshots.
    ///
    /// A display is considered fullscreen if **any** of these six signals fires:
    /// 0. `nonDesktopDisplayKeys` contains the display (an AppKit Desktop-Space anchor without
    ///    `.fullScreenAuxiliary` reports `isOnActiveSpace == false` — catches every native
    ///    Full-Screen Space, Split View, and Safari/WebKit video Space even when macOS's
    ///    "Automatically hide and show the menu bar" is set to **Never**).
    /// 1. `barHeight >= 4` and an opaque non-system window (`layer >= 0`) covers `screenFrameAX`
    ///    (borderless HTML5 videos, legacy player fullscreen, games, presentations).
    /// 2. An opaque non-system elevated window (`layer > 0`) covers `screenFrameAX` or
    ///    `visibleFrameAX` (elevated video overlays, Keynote, display-captured games).
    /// 3. `!autoHidesMenuBar` and no `Window Server` `"Menubar"` window intersects `screenFrameAX`
    ///    (native Full-Screen Spaces, Split View, and `.hideMenuBar` video players — including
    ///    below-notch windows on MacBooks).
    /// 4. Any candidate `layer == 0` window's app reports `AXFullScreen == true` on this display
    ///    (protects native Full-Screen Spaces & Split View even while hovering the menu bar or
    ///    when the menu bar is globally auto-hidden or never hidden).
    /// 5. `barHeight < 4` (auto-hidden menu bar) and an opaque `layer == 0` window covering
    ///    `screenFrameAX` lacks standard window chrome (`!hasStandardChrome`).
    static func detect(
        displays: [DisplaySnapshot],
        windows: [WindowSnapshot],
        menubarRects: [CGRect],
        autoHidesMenuBar: Bool,
        nonDesktopDisplayKeys: Set<String> = [],
        ownPID: pid_t = 0,
        axProbe: ((WindowSnapshot, DisplaySnapshot) -> WindowAXTraits?)? = nil
    ) -> Set<String> {
        let shieldingMax = Int(CGShieldingWindowLevel())
        let relevantWindows = windows.filter { w in
            w.layer >= 0
                && w.layer <= shieldingMax
                && w.alpha >= minimumOpaqueAlpha
                && (ownPID == 0 || w.ownerPID != ownPID)
                && !ignoredOwners.contains(w.ownerName)
        }

        var fullscreen = Set<String>()

        for display in displays {
            // Signal 0: Native Full-Screen Space detected directly via Desktop-Space anchor.
            if nonDesktopDisplayKeys.contains(display.key) {
                fullscreen.insert(display.key)
                continue
            }

            let screenRect = display.screenFrameAX
            let visibleRect = display.visibleFrameAX

            // Signal 1 & 2: Full-display or elevated-layer full-frame window.
            let hasFullOrElevatedCover = relevantWindows.contains { w in
                if w.layer > 0 {
                    return covers(w.boundsAX, rect: screenRect) || covers(w.boundsAX, rect: visibleRect)
                }
                if display.barHeight >= menuBarThreshold {
                    return covers(w.boundsAX, rect: screenRect)
                }
                return false
            }
            if hasFullOrElevatedCover {
                fullscreen.insert(display.key)
                continue
            }

            // Signal 3: Menu bar absent on a display when global auto-hide is off.
            if !autoHidesMenuBar {
                let hasMenuBar = menubarRects.contains { $0.intersects(screenRect) }
                if !hasMenuBar {
                    fullscreen.insert(display.key)
                    continue
                }
            }

            // Signal 4 & 5: Lazy AX probe only for full-height / full-screen candidates on this display.
            guard let axProbe else { continue }
            for w in relevantWindows where w.layer == 0 {
                guard isAXCandidate(windowBoundsAX: w.boundsAX, on: display) else { continue }
                guard let traits = axProbe(w, display) else { continue }
                if traits.isAXFullScreen {
                    fullscreen.insert(display.key)
                    break
                }
                if display.barHeight < menuBarThreshold
                    && covers(w.boundsAX, rect: screenRect)
                    && !traits.hasStandardChrome {
                    fullscreen.insert(display.key)
                    break
                }
            }
        }

        return fullscreen
    }

    // MARK: - Coordinate & Display Helpers

    /// Converts a Cocoa `NSScreen.frame` (bottom-left primary origin) into AX/CG coordinates
    /// (top-left primary origin, y increasing downward).
    static func screenFrameAX(cocoaFrame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: cocoaFrame.minX,
               y: primaryHeight - cocoaFrame.maxY,
               width: cocoaFrame.width,
               height: cocoaFrame.height)
    }

    /// Stable per-display UUID string matching `MenuBarOverlayController.displayKey(for:)`.
    static func displayKey(for screen: NSScreen) -> String {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(number)) else {
            return String(number)
        }
        return CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
    }

    /// Mirrors macOS's global "Automatically hide and show the menu bar" preference.
    static var autoHidesMenuBar: Bool {
        let value = CFPreferencesCopyAppValue("_HIHideMenuBar" as CFString, kCFPreferencesAnyApplication)
        return (value as? Bool) ?? false
    }

    /// Builds `DisplaySnapshot` entries for all active `NSScreen`s (must be called on main thread).
    static func displaySnapshots(for screens: [NSScreen]) -> [DisplaySnapshot] {
        guard let primary = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first else {
            return []
        }
        let primaryHeight = primary.frame.maxY
        return screens.map { screen in
            DisplaySnapshot(
                key: displayKey(for: screen),
                screenFrameAX: screenFrameAX(cocoaFrame: screen.frame, primaryHeight: primaryHeight),
                visibleFrameAX: screenFrameAX(cocoaFrame: screen.visibleFrame, primaryHeight: primaryHeight)
            )
        }
    }

    /// Parses raw `CGWindowListCopyWindowInfo` dictionaries into window and menu-bar snapshots.
    static func parseWindowList(_ entries: [[String: Any]]) -> (windows: [WindowSnapshot], menubarRects: [CGRect]) {
        var windows: [WindowSnapshot] = []
        var menubarRects: [CGRect] = []
        windows.reserveCapacity(entries.count)

        for entry in entries {
            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary else { continue }
            var bounds = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(boundsDict as CFDictionary, &bounds) else { continue }

            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            let windowName = (entry[kCGWindowName as String] as? String) ?? ""
            if ownerName == "Window Server" && windowName == "Menubar" {
                menubarRects.append(bounds)
                continue
            }

            let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            let ownerPID = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            guard layer >= 0, alpha > 0 else { continue }

            windows.append(WindowSnapshot(
                windowID: CGWindowID(number),
                ownerPID: pid_t(ownerPID),
                ownerName: ownerName,
                layer: layer,
                alpha: alpha,
                boundsAX: bounds
            ))
        }
        return (windows, menubarRects)
    }

    /// Live fullscreen display check over pre-captured `DisplaySnapshot`s and raw CG window entries.
    /// Safe to call from any queue (never touches `NSScreen.screens`).
    static func detectLive(
        displays: [DisplaySnapshot],
        rawEntries: [[String: Any]],
        nonDesktopDisplayKeys: Set<String> = [],
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> Set<String> {
        guard !displays.isEmpty else { return [] }
        let parsed = parseWindowList(rawEntries)
        #if !MAS_HELPER
        let axCache = LiveAXProbeCache()
        let probe: ((WindowSnapshot, DisplaySnapshot) -> WindowAXTraits?)? = AXIsProcessTrusted()
            ? { axCache.probe($0, on: $1) }
            : nil
        #else
        let probe: ((WindowSnapshot, DisplaySnapshot) -> WindowAXTraits?)? = nil
        #endif
        return detect(
            displays: displays,
            windows: parsed.windows,
            menubarRects: parsed.menubarRects,
            autoHidesMenuBar: autoHidesMenuBar,
            nonDesktopDisplayKeys: nonDesktopDisplayKeys,
            ownPID: ownPID,
            axProbe: probe
        )
    }

    /// Convenience main-thread helper for AppKit overlay controllers.
    @MainActor
    static func liveFullscreenDisplayKeys(
        for screens: [NSScreen],
        nonDesktopDisplayKeys: Set<String>? = nil
    ) -> Set<String> {
        let displays = displaySnapshots(for: screens)
        guard !displays.isEmpty,
              let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]] else {
            return []
        }
        let nonDesktop = nonDesktopDisplayKeys ?? FullscreenSpaceAnchor.shared.liveNonDesktopDisplayKeys()
        return detectLive(displays: displays, rawEntries: entries, nonDesktopDisplayKeys: nonDesktop)
    }
}

/// Maintains one tiny, invisible (`alphaValue = 0`), click-through Desktop-Space anchor window per
/// active display without `.fullScreenAuxiliary`.
///
/// Because macOS places `[.canJoinAllSpaces, .stationary]` windows (without `.fullScreenAuxiliary`)
/// on every Desktop Space and *never* on any Native Full-Screen Space, `window.isOnActiveSpace`
/// returns `false` the instant a display switches to a native Full-Screen Space, Split View, or
/// Safari/WebKit full-screen video Space — even when macOS's "Automatically hide and show the menu
/// bar" is set to **Never**.
final class FullscreenSpaceAnchor {
    static let shared = FullscreenSpaceAnchor()

    private let lock = NSLock()
    private var cachedNonDesktop: Set<String> = []
    private var clientCount = 0

    // Main-thread state
    private var anchors: [String: NSWindow] = [:]
    private var observers: [NSObjectProtocol] = []
    private var refreshTimer: Timer?

    private init() {}

    /// Thread-safe read of displays currently NOT on a Desktop Space (i.e. on a native Full-Screen
    /// Space). Safe to call from background worker queues such as `WindowMarginGuard.queue`.
    func cachedNonDesktopDisplayKeys() -> Set<String> {
        lock.lock()
        let copy = cachedNonDesktop
        lock.unlock()
        return copy
    }

    func retain() {
        let work = { [self] in
            clientCount += 1
            if clientCount == 1 {
                installObserversOnMain()
                rebuildAnchorsOnMain()
                startRefreshTimerOnMain()
            } else {
                refreshStateOnMain()
            }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    func release() {
        let work = { [self] in
            clientCount = max(0, clientCount - 1)
            guard clientCount == 0 else { return }
            stopRefreshTimerOnMain()
            removeObserversOnMain()
            for window in anchors.values { window.orderOut(nil) }
            anchors.removeAll()
            storeNonDesktop([])
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    @MainActor
    func liveNonDesktopDisplayKeys() -> Set<String> {
        guard !anchors.isEmpty else { return [] }
        let keys = computeNonDesktopOnMain()
        storeNonDesktop(keys)
        return keys
    }

    private func storeNonDesktop(_ keys: Set<String>) {
        lock.lock()
        cachedNonDesktop = keys
        lock.unlock()
    }

    private func computeNonDesktopOnMain() -> Set<String> {
        var result = Set<String>()
        for (key, window) in anchors {
            // Only flag as non-desktop when the anchor itself was ordered onto Desktop Spaces
            // (`isVisible`) yet is absent from the display's active Space.
            if window.isVisible && !window.isOnActiveSpace {
                result.insert(key)
            }
        }
        return result
    }

    private func refreshStateOnMain() {
        storeNonDesktop(computeNonDesktopOnMain())
    }

    private func rebuildAnchorsOnMain() {
        let screens = NSScreen.screens
        var seen = Set<String>()
        for screen in screens {
            let key = FullscreenDisplayDetector.displayKey(for: screen)
            seen.insert(key)
            let frame = NSRect(x: screen.frame.minX, y: screen.frame.minY, width: 1, height: 1)
            let window = anchors[key] ?? {
                let w = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
                w.alphaValue = 0
                w.isOpaque = false
                w.backgroundColor = .clear
                w.hasShadow = false
                w.ignoresMouseEvents = true
                w.isReleasedWhenClosed = false
                w.isMovable = false
                w.canHide = false
                w.hidesOnDeactivate = false
                w.animationBehavior = .none
                w.sharingType = .none
                w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
                w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
                anchors[key] = w
                return w
            }()
            if window.frame != frame {
                window.setFrame(frame, display: false)
            }
            if !window.isVisible {
                window.orderBack(nil)
            }
        }
        for (key, window) in anchors where !seen.contains(key) {
            window.orderOut(nil)
            anchors[key] = nil
        }
        refreshStateOnMain()
    }

    private func installObserversOnMain() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.rebuildAnchorsOnMain()
        })
        observers.append(workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshStateOnMain()
        })
        observers.append(workspace.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshStateOnMain()
        })
        observers.append(workspace.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.rebuildAnchorsOnMain()
        })
    }

    private func removeObserversOnMain() {
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        for obs in observers {
            center.removeObserver(obs)
            workspace.removeObserver(obs)
        }
        observers.removeAll()
    }

    private func startRefreshTimerOnMain() {
        stopRefreshTimerOnMain()
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            self?.refreshStateOnMain()
        }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func stopRefreshTimerOnMain() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }
}

/// Tracks per-display fullscreen exit transitions so margin enforcement waits briefly for macOS
/// and the app to finish restoring desktop window geometry after exiting full-screen mode.
struct FullscreenExitGrace {
    static let defaultDuration: TimeInterval = 0.35

    private(set) var activeFullscreen: Set<String> = []
    private var graceUntil: [String: TimeInterval] = [:]

    /// Updates tracked fullscreen state and returns all display keys that should currently suppress
    /// margin clamping (either actively fullscreen or within the post-exit settle window).
    mutating func update(
        fullscreenKeys: Set<String>,
        now: TimeInterval,
        duration: TimeInterval = FullscreenExitGrace.defaultDuration
    ) -> Set<String> {
        let exited = activeFullscreen.subtracting(fullscreenKeys)
        for key in exited {
            graceUntil[key] = now + duration
        }
        for key in fullscreenKeys {
            graceUntil[key] = nil
        }
        graceUntil = graceUntil.filter { $0.value > now }
        activeFullscreen = fullscreenKeys
        return fullscreenKeys.union(graceUntil.keys)
    }

    mutating func reset() {
        activeFullscreen.removeAll()
        graceUntil.removeAll()
    }
}

#if !MAS_HELPER
/// Per-pass cache of AX window lists keyed by PID so checking multiple candidate windows from
/// the same app only performs one Accessibility IPC round-trip.
private final class LiveAXProbeCache {
    private struct Entry {
        let element: AXUIElement
        let frame: CGRect
    }

    private var windowsByPID: [pid_t: [Entry]] = [:]

    func probe(_ snapshot: FullscreenDisplayDetector.WindowSnapshot,
               on display: FullscreenDisplayDetector.DisplaySnapshot) -> FullscreenDisplayDetector.WindowAXTraits? {
        let entries = axWindows(for: snapshot.ownerPID)
        guard !entries.isEmpty else { return nil }

        // Display-wide AXFullScreen check for this app: native fullscreen windows (especially with
        // a persistent menu bar or floating titlebar) frequently report an AX frame that differs
        // from CGWindowBounds by 28–58 pt, so do NOT require an 8 pt frame match for AXFullScreen.
        for entry in entries {
            let center = CGPoint(x: entry.frame.midX, y: entry.frame.midY)
            if display.screenFrameAX.contains(center),
               (axValue(entry.element, "AXFullScreen") as? NSNumber)?.boolValue == true {
                return FullscreenDisplayDetector.WindowAXTraits(
                    isAXFullScreen: true,
                    hasStandardChrome: true
                )
            }
        }

        var matchedChrome = false
        var matchedAny = false

        for entry in entries {
            guard abs(entry.frame.minX - snapshot.boundsAX.minX) <= 8,
                  abs(entry.frame.minY - snapshot.boundsAX.minY) <= 8,
                  abs(entry.frame.width - snapshot.boundsAX.width) <= 8,
                  abs(entry.frame.height - snapshot.boundsAX.height) <= 8 else { continue }
            matchedAny = true
            if hasStandardChrome(entry.element) {
                matchedChrome = true
            }
        }
        guard matchedAny else {
            // The app exposes normal AX windows, yet this full-display CGWindow is not among them
            // (typical of borderless browser/WebKit video overlay surfaces).
            return FullscreenDisplayDetector.WindowAXTraits(
                isAXFullScreen: false,
                hasStandardChrome: false
            )
        }
        return FullscreenDisplayDetector.WindowAXTraits(
            isAXFullScreen: false,
            hasStandardChrome: matchedChrome
        )
    }

    private func axWindows(for pid: pid_t) -> [Entry] {
        if let cached = windowsByPID[pid] { return cached }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var elements: [AXUIElement] = []
        if let array = axValue(app, kAXWindowsAttribute) as? NSArray {
            for raw in array where CFGetTypeID(raw as CFTypeRef) == AXUIElementGetTypeID() {
                elements.append(raw as! AXUIElement)
            }
        }
        // Some browser/WebKit fullscreen video windows appear on AXFocusedWindow or AXMainWindow
        // even if omitted or delayed in AXWindows.
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let extra = axValue(app, attr),
               CFGetTypeID(extra as CFTypeRef) == AXUIElementGetTypeID() {
                let win = extra as! AXUIElement
                if !elements.contains(where: { CFEqual($0, win) }) {
                    elements.append(win)
                }
            }
        }

        let entries: [Entry] = elements.compactMap { win in
            guard let frame = axFrame(win) else { return nil }
            return Entry(element: win, frame: frame)
        }
        windowsByPID[pid] = entries
        return entries
    }

    private func hasStandardChrome(_ window: AXUIElement) -> Bool {
        if let subrole = axValue(window, kAXSubroleAttribute) as? String,
           subrole != kAXStandardWindowSubrole {
            return false
        }
        return axValue(window, kAXCloseButtonAttribute) != nil
            || axValue(window, kAXMinimizeButtonAttribute) != nil
            || axValue(window, "AXFullScreenButton") != nil
            || axValue(window, kAXZoomButtonAttribute) != nil
    }

    private func axFrame(_ window: AXUIElement) -> CGRect? {
        guard let rawPosition = axValue(window, kAXPositionAttribute),
              let rawSize = axValue(window, kAXSizeAttribute),
              CFGetTypeID(rawPosition as CFTypeRef) == AXValueGetTypeID(),
              CFGetTypeID(rawSize as CFTypeRef) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(rawPosition as! AXValue, .cgPoint, &point),
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    private func axValue(_ element: AXUIElement, _ attribute: String) -> Any? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }
}
#endif
