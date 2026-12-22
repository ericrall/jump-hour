import AppKit
import CoreGraphics
import Foundation

/// How Notification Center animates when toggled by clicking `jump hour`'s menu-bar icon.
enum NotificationCenterAnimation: String, CaseIterable, Sendable {
    /// Smooth, critically-damped slide from the right edge (`progress` 0.01 → 0.05 → 0.10,
    /// exit velocity +20 on open; +35 on close) with zero overshoot or flash-then-slide.
    case slide
    /// Instant rest at the target open coordinate (`progress` 1.0, exit velocity 0 on open;
    /// +9999 on close) with no slide-in animation.
    case snap

    var title: String {
        switch self {
        case .slide: return "Slide"
        case .snap: return "Snap"
        }
    }
}

/// Pure field-4205 `FluidTouchGesture` synthesizer for opening and closing macOS Notification
/// Center without revealing the hidden system clock or linking any private frameworks.
///
/// Verified empirically on macOS 27.3 (26C60) while `MBAssessmentModeAssertion` (`Hide System
/// Clock`) is active:
/// - **Open (`Slide`)**: `CGEventType 31`, IOHID type `27` (`FluidTouchGesture`), motion `9`
///   (`kIOHIDGestureMotionFromRightEdge`), flavor `1` (`NotificationCenterPrimary`), progress
///   `0.01 → 0.05 → 0.10`, exit velocity `+20` on `Ended` (critically-damped glide from the right
///   edge starting ~46 ms after click with zero overshoot or flash-then-slide).
/// - **Open (`Snap`)**: same gesture with progress `1.0`, exit velocity `0` on `Ended` (lands
///   directly at rest at the open coordinate with zero slide-in animation).
/// - **Close**: same gesture family with motion `1` (`kIOHIDGestureMotionHorizontalX`), progress
///   `1.0`, exit velocity `+35` (`Slide`) or `+9999` (`Snap`) on `Ended`.
///
/// Each gesture event is paired with an empty `CGEventType 29` companion on `.cgSessionEventTap`.
/// The field-4205 binary queue-element layout matches `IOHIDEventCreateData` byte-for-byte and is
/// attached via public `CGEvent.data` + `CGEvent(withDataAllocator:data:)`.
enum NotificationCenterSwipe {
    static let payloadField: UInt16 = 4205
    static let gestureEventType: Int64 = 31
    static let companionEventType: Int64 = 29
    static let fluidTouchGestureHIDType: UInt32 = 27
    static let velocityHIDType: UInt32 = 9

    static let motionFromRightEdge: UInt16 = 9
    static let motionHorizontalX: UInt16 = 1
    static let flavorNotificationCenterPrimary: UInt16 = 1

    static let phaseBegan: Int64 = 1
    static let phaseChanged: Int64 = 2
    static let phaseEnded: Int64 = 4

    /// Reusable static empty type-29 companion event (carries no timestamp or mutable state).
    static let cachedCompanion: CGEvent? = companion()

    static func fixed1616(_ value: Double) -> Int32 {
        let clamped = Int32(clamping: Int64((value * 65536).rounded(.towardZero)))
        return clamped == 0 && value != 0 ? (value > 0 ? 1 : -1) : clamped
    }

    /// Serializes a little-endian packed `IOHIDEvent` queue element for a `FluidTouchGesture`
    /// (40-byte primary event, plus a 28-byte `Velocity` child on `Ended` or non-zero velocity).
    static func iohidPayload(phase: Int64,
                             progress: Double,
                             positionX: Double = 0.1,
                             velocityX: Double,
                             timestamp: UInt64,
                             motion: UInt16,
                             flavor: UInt16 = flavorNotificationCenterPrimary) -> Data {
        let includeVelocity = velocityX != 0 || phase == phaseEnded
        var data = Data()
        data.reserveCapacity(includeVelocity ? 96 : 68)
        func u64(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }

        // 28-byte IOHID queue element header
        u64(timestamp)
        u64(0) // senderID
        u32(0) // options
        u32(0) // attributeLength
        u32(includeVelocity ? 2 : 1)

        // 40-byte FluidTouchGesture event (type 27)
        u32(40)
        u32(fluidTouchGestureHIDType)
        u32(UInt32(truncatingIfNeeded: (phase & 0xFF) << 24))
        data.append(contentsOf: [0, 0, 0, 0]) // depth = 0
        i32(fixed1616(positionX))
        i32(0)
        i32(0)
        u32(0) // swipe mask
        u16(motion)
        u16(flavor)
        i32(fixed1616(progress))

        if includeVelocity {
            // 28-byte Velocity child event (type 9)
            u32(28)
            u32(velocityHIDType)
            u32(0)
            data.append(contentsOf: [1, 0, 0, 0]) // depth = 1
            i32(fixed1616(velocityX))
            i32(0)
            i32(0)
        }
        return data
    }

    /// Appends `[u16 length, u16 4205, payload]` (big-endian TLV header) to a serialized `CGEvent`
    /// whose format header starts with `[0, 0, 0, 2]`.
    static func appendPayload(_ serialised: Data, _ payload: Data) -> Data? {
        guard serialised.count >= 4,
              Array(serialised.prefix(4)) == [0, 0, 0, 2],
              payload.count <= 0xFFFF else {
            return nil
        }
        var out = serialised
        out.append(contentsOf: [
            UInt8(payload.count >> 8),
            UInt8(payload.count & 0xFF),
            UInt8(payloadField >> 8),
            UInt8(payloadField & 0xFF),
        ])
        out.append(payload)
        return out
    }

    /// Builds a single augmented `FluidTouchGesture` `CGEvent` carrying its field-4205 IOHID
    /// payload. Nothing is posted here.
    static func event(phase: Int64,
                      progress: Double,
                      velocityX: Double,
                      motion: UInt16,
                      flavor: UInt16 = flavorNotificationCenterPrimary,
                      now: UInt64 = mach_absolute_time()) -> CGEvent? {
        guard let event = CGEvent(source: nil) else { return nil }
        func setInt(_ field: UInt32, _ value: Int64) {
            event.setIntegerValueField(CGEventField(rawValue: field)!, value: value)
        }
        func setDouble(_ field: UInt32, _ value: Double) {
            event.setDoubleValueField(CGEventField(rawValue: field)!, value: value)
        }
        setInt(55, gestureEventType)
        setInt(110, Int64(fluidTouchGestureHIDType))
        setInt(132, phase)
        setDouble(124, progress)
        setInt(123, Int64(motion))
        setInt(134, phase)
        setDouble(138, Double(flavor))
        setDouble(169, Double(now))
        setDouble(125, 0.1)
        if velocityX != 0 { setDouble(129, velocityX) }

        guard let raw = event.data as Data?,
              let augmented = appendPayload(raw, iohidPayload(phase: phase,
                                                              progress: progress,
                                                              positionX: 0.1,
                                                              velocityX: velocityX,
                                                              timestamp: now,
                                                              motion: motion,
                                                              flavor: flavor)) else {
            return nil
        }
        return CGEvent(withDataAllocator: kCFAllocatorDefault, data: augmented as CFData)
    }

    /// Three-event right-edge swipe left (`Began`, `Changed`, `Ended`) that opens Notification
    /// Center with either a smooth critically-damped `.slide` or instant `.snap`. Nothing is posted
    /// here.
    static func openEvents(style: NotificationCenterAnimation = .slide,
                           now: UInt64 = mach_absolute_time()) -> [CGEvent]? {
        let phases = [phaseBegan, phaseChanged, phaseEnded]
        let progresses: [Double]
        let endVelocity: Double
        switch style {
        case .slide:
            progresses = [0.01, 0.05, 0.10]
            endVelocity = 20
        case .snap:
            progresses = [1.0, 1.0, 1.0]
            endVelocity = 0
        }

        var out: [CGEvent] = []
        out.reserveCapacity(3)
        for (phase, progress) in zip(phases, progresses) {
            let velocity = (phase == phaseEnded) ? endVelocity : 0
            guard let ev = event(phase: phase, progress: progress, velocityX: velocity,
                                 motion: motionFromRightEdge, now: now) else {
                return nil
            }
            out.append(ev)
        }
        return out
    }

    /// Three-event horizontal swipe right (`Began`, `Changed`, `Ended`) that closes an open
    /// Notification Center drawer with either a smooth `.slide` or instant `.snap`. Nothing is
    /// posted here.
    static func closeEvents(style: NotificationCenterAnimation = .slide,
                            now: UInt64 = mach_absolute_time()) -> [CGEvent]? {
        let endVelocity: Double = (style == .snap) ? 9999 : 35
        var out: [CGEvent] = []
        out.reserveCapacity(3)
        for phase in [phaseBegan, phaseChanged, phaseEnded] {
            let velocity: Double = phase == phaseEnded ? endVelocity : 0
            guard let ev = event(phase: phase, progress: 1.0, velocityX: velocity,
                                 motion: motionHorizontalX, now: now) else {
                return nil
            }
            out.append(ev)
        }
        return out
    }

    /// Empty type-29 companion event posted after each gesture event.
    static func companion() -> CGEvent? {
        guard let event = CGEvent(source: nil) else { return nil }
        event.setIntegerValueField(CGEventField(rawValue: 55)!, value: companionEventType)
        return event
    }
}

/// Pure state machine distinguishing a stationary `⌘-click` on the menu-bar icon (opens or closes
/// `jump hour`'s settings panel) from a `⌘-drag` (reorders the menu-bar icon natively).
struct StatusItemCommandClick {
    enum Action: Equatable {
        case none
        case openPanel
        case closePanel
    }

    static let dragThreshold: CGFloat = 4
    static let hitSlop: CGFloat = 2

    private var downLocation: CGPoint?
    private var dragged = false
    private var wasPanelOpen = false

    mutating func mouseDown(at point: CGPoint,
                            hasCommand: Bool,
                            inHitRects rects: [CGRect],
                            panelOpen: Bool) {
        guard hasCommand,
              rects.contains(where: { $0.insetBy(dx: -Self.hitSlop, dy: -Self.hitSlop).contains(point) }) else {
            reset()
            return
        }
        downLocation = point
        dragged = false
        wasPanelOpen = panelOpen
    }

    mutating func mouseDragged(to point: CGPoint) {
        guard let start = downLocation else { return }
        if hypot(point.x - start.x, point.y - start.y) >= Self.dragThreshold {
            dragged = true
        }
    }

    mutating func mouseUp(at point: CGPoint) -> Action {
        guard let start = downLocation else { return .none }
        let moved = dragged || hypot(point.x - start.x, point.y - start.y) >= Self.dragThreshold
        let wasOpen = wasPanelOpen
        reset()
        guard !moved else { return .none }
        return wasOpen ? .closePanel : .openPanel
    }

    mutating func reset() {
        downLocation = nil
        dragged = false
        wasPanelOpen = false
    }

    /// Converts an AppKit screen-coordinate rectangle (bottom-left primary origin) into
    /// CoreGraphics global display coordinates (top-left primary origin, matching `CGEvent.location`).
    static func cgRect(fromAppKit rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX,
               y: primaryScreenHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }
}

/// Lightweight window descriptor used to verify whether a plain click in the global event tap
/// actually hit a visible, unobstructed menu bar and whether Notification Center is open.
struct StatusItemClickWindow {
    let ownerPID: Int32
    let ownerName: String
    let windowName: String
    let layer: Int
    let bounds: CGRect
}

/// Pure decision result from inspecting on-screen windows at a menu-bar click location.
struct StatusItemClickContext: Equatable {
    let menuBarVisibleAtPoint: Bool
    let occludedAboveMenuBar: Bool
    let notificationCenterOpen: Bool

    /// True only when the click hit an actually visible menu bar with no higher-layer modal,
    /// dropdown menu, or overlay covering it.
    var canTriggerFromTap: Bool {
        menuBarVisibleAtPoint && !occludedAboveMenuBar
    }
}

/// Toggles macOS Notification Center via synthetic field-4205 `FluidTouchGesture` trackpad edge
/// swipes so `Hide System Clock` stays continuously active and Apple's clock never flashes.
enum NotificationCenterControl {
    private static let stateLock = NSLock()
    private static var lastToggleTime: TimeInterval = 0
    private static var pendingTapClickTime: TimeInterval = 0
    private static var cachedTrust = false
    private static var cachedNCPids: [pid_t] = []

    /// Minimum interval between two distinct toggle triggers.
    static let toggleDebounce: TimeInterval = 0.14
    /// Maximum age for deduplicating the delayed AppKit `mouseDown` that follows a tap-handled click.
    static let tapDedupeWindow: TimeInterval = 0.35

    /// Only the direct build can post system CGEvents; the App Store sandbox cannot.
    static var isAvailable: Bool {
        #if MAS_HELPER
        return false
        #else
        return true
        #endif
    }

    /// Pre-warms Accessibility trust, `com.apple.notificationcenterui` PID, and the static
    /// companion event off the main thread at launch so even the very first click has zero cold-start
    /// lookup overhead.
    static func warmCaches() {
        #if !MAS_HELPER
        DispatchQueue.global(qos: .utility).async {
            _ = isTrusted
            _ = currentNotificationCenterPIDs()
            _ = NotificationCenterSwipe.cachedCompanion
        }
        #endif
    }

    /// Live Accessibility / PostEvent permission check (refreshes the hot-path cache too).
    static var isTrusted: Bool {
        #if MAS_HELPER
        return false
        #else
        let trusted = CGPreflightPostEventAccess()
        stateLock.lock()
        cachedTrust = trusted
        stateLock.unlock()
        return trusted
        #endif
    }

    /// Hot-path trust check: avoids the ~8–11 ms synchronous TCC XPC call on every click once
    /// permission has been confirmed during this launch.
    private static var isTrustedFast: Bool {
        #if MAS_HELPER
        return false
        #else
        stateLock.lock()
        let cached = cachedTrust
        stateLock.unlock()
        if cached { return true }
        return isTrusted
        #endif
    }

    @discardableResult
    static func requestAccess() -> Bool {
        #if MAS_HELPER
        return false
        #else
        let granted = CGRequestPostEventAccess()
        stateLock.lock()
        cachedTrust = granted
        stateLock.unlock()
        return granted
        #endif
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Pure evaluator for unit tests and the single-pass `CGWindowList` click check.
    ///
    /// - Menu bar check accepts a small vertical tolerance (`-2...+4 pt`) so clicking the bottom
    ///   row of a 30 pt icon sitting over macOS's 29 pt `Menubar` window still qualifies, while a
    ///   hidden/fullscreen menu bar (absent from the display) cleanly returns `false`.
    /// - Occlusion checks non-own windows above status-bar level (`layer > 25`), ignoring Window
    ///   Server's click-through privacy `StatusIndicator` dot.
    static func evaluateClickContext(at point: CGPoint,
                                     windows: [StatusItemClickWindow],
                                     ownPID: Int32,
                                     ncPIDs: Set<Int32>) -> StatusItemClickContext {
        var menuBarVisible = false
        var occluded = false
        var ncOpen = false

        for w in windows {
            if !ncOpen && w.layer > 0 && ncPIDs.contains(w.ownerPID) {
                ncOpen = true
            }
            if !menuBarVisible && w.ownerName == "Window Server" && w.windowName == "Menubar" {
                let expanded = CGRect(x: w.bounds.minX,
                                      y: w.bounds.minY - 2,
                                      width: w.bounds.width,
                                      height: w.bounds.height + 6)
                if expanded.contains(point) {
                    menuBarVisible = true
                }
            }
            if !occluded && w.layer > 25 && w.ownerPID != ownPID {
                let isStatusIndicator = w.ownerName == "Window Server" && w.windowName == "StatusIndicator"
                if !isStatusIndicator && w.bounds.contains(point) {
                    occluded = true
                }
            }
        }

        return StatusItemClickContext(
            menuBarVisibleAtPoint: menuBarVisible,
            occludedAboveMenuBar: occluded,
            notificationCenterOpen: ncOpen
        )
    }

    #if !MAS_HELPER
    /// Resolves and caches `com.apple.notificationcenterui`'s PID(s) so clicks avoid an
    /// `NSRunningApplication` lookup unless the LaunchAgent restarted.
    static func currentNotificationCenterPIDs() -> [pid_t] {
        stateLock.lock()
        let existing = cachedNCPids
        stateLock.unlock()

        if !existing.isEmpty && existing.allSatisfy({ kill($0, 0) == 0 }) {
            return existing
        }
        let fresh = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.notificationcenterui")
            .map { $0.processIdentifier }
        stateLock.lock()
        cachedNCPids = fresh
        stateLock.unlock()
        return fresh
    }

    private static let keyOwnerPID = Unmanaged.passUnretained(kCGWindowOwnerPID).toOpaque()
    private static let keyOwnerName = Unmanaged.passUnretained(kCGWindowOwnerName).toOpaque()
    private static let keyWindowName = Unmanaged.passUnretained(kCGWindowName).toOpaque()
    private static let keyLayer = Unmanaged.passUnretained(kCGWindowLayer).toOpaque()
    private static let keyBounds = Unmanaged.passUnretained(kCGWindowBounds).toOpaque()

    /// Single-pass `CFArray`/`CFDictionary` scan of non-desktop on-screen windows (~0.25 ms).
    static func inspectClickContext(at point: CGPoint, ownPID: Int32) -> StatusItemClickContext {
        let ncPids = currentNotificationCenterPIDs()
        guard let cfList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) else {
            return StatusItemClickContext(menuBarVisibleAtPoint: false,
                                          occludedAboveMenuBar: false,
                                          notificationCenterOpen: false)
        }

        var menuBarVisible = false
        var occluded = false
        var ncOpen = false

        let count = CFArrayGetCount(cfList)
        for i in 0..<count {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(cfList, i), to: CFDictionary.self)

            var layer = 0
            if let rawLayer = CFDictionaryGetValue(dict, keyLayer) {
                layer = Unmanaged<NSNumber>.fromOpaque(rawLayer).takeUnretainedValue().intValue
            }

            var pid: Int32 = 0
            if let rawPID = CFDictionaryGetValue(dict, keyOwnerPID) {
                pid = Unmanaged<NSNumber>.fromOpaque(rawPID).takeUnretainedValue().int32Value
            }

            if !ncOpen && layer > 0 && ncPids.contains(pid) {
                ncOpen = true
            }

            // Only extract names/bounds for the handful of windows at or above menu-bar layer.
            guard layer >= 24 else { continue }

            let ownerName: String
            if let rawOwner = CFDictionaryGetValue(dict, keyOwnerName) {
                ownerName = Unmanaged<CFString>.fromOpaque(rawOwner).takeUnretainedValue() as String
            } else {
                ownerName = ""
            }

            if !menuBarVisible && layer == 24 && ownerName == "Window Server" {
                if let rawName = CFDictionaryGetValue(dict, keyWindowName) {
                    let name = Unmanaged<CFString>.fromOpaque(rawName).takeUnretainedValue() as String
                    if name == "Menubar",
                       let rawBounds = CFDictionaryGetValue(dict, keyBounds) {
                        var rect = CGRect.zero
                        let boundsDict = unsafeBitCast(rawBounds, to: CFDictionary.self)
                        if CGRectMakeWithDictionaryRepresentation(boundsDict, &rect) {
                            let expanded = CGRect(x: rect.minX,
                                                  y: rect.minY - 2,
                                                  width: rect.width,
                                                  height: rect.height + 6)
                            if expanded.contains(point) {
                                menuBarVisible = true
                            }
                        }
                    }
                }
            } else if !occluded && layer > 25 && pid != ownPID {
                let windowName: String
                if let rawName = CFDictionaryGetValue(dict, keyWindowName) {
                    windowName = Unmanaged<CFString>.fromOpaque(rawName).takeUnretainedValue() as String
                } else {
                    windowName = ""
                }
                let isStatusIndicator = ownerName == "Window Server" && windowName == "StatusIndicator"
                if !isStatusIndicator,
                   let rawBounds = CFDictionaryGetValue(dict, keyBounds) {
                    var rect = CGRect.zero
                    let boundsDict = unsafeBitCast(rawBounds, to: CFDictionary.self)
                    if CGRectMakeWithDictionaryRepresentation(boundsDict, &rect),
                       rect.contains(point) {
                        occluded = true
                    }
                }
            }
        }

        return StatusItemClickContext(
            menuBarVisibleAtPoint: menuBarVisible,
            occludedAboveMenuBar: occluded,
            notificationCenterOpen: ncOpen
        )
    }
    #endif

    /// Checks whether Notification Center's drawer is currently visible on screen by matching
    /// `com.apple.notificationcenterui`'s cached PID and requiring a positive window layer
    /// (Desktop widgets live at negative layers and are excluded).
    static func isNotificationCenterOpen() -> Bool {
        #if MAS_HELPER
        return false
        #else
        let ncPids = currentNotificationCenterPIDs()
        guard !ncPids.isEmpty,
              let cfList = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements],
                  kCGNullWindowID
              ) else {
            return false
        }
        let count = CFArrayGetCount(cfList)
        for i in 0..<count {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(cfList, i), to: CFDictionary.self)
            guard let rawPID = CFDictionaryGetValue(dict, keyOwnerPID) else { continue }
            let pid = Unmanaged<NSNumber>.fromOpaque(rawPID).takeUnretainedValue().int32Value
            guard ncPids.contains(pid),
                  let rawLayer = CFDictionaryGetValue(dict, keyLayer) else { continue }
            let layer = Unmanaged<NSNumber>.fromOpaque(rawLayer).takeUnretainedValue().intValue
            if layer > 0 { return true }
        }
        return false
        #endif
    }

    /// Consumes a recent tap-triggered click so AppKit's subsequent `ClockIconView.mouseDown`
    /// does not double-toggle the same physical click.
    static func consumeTapHandled(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard pendingTapClickTime > 0 else { return false }
        let age = now - pendingTapClickTime
        pendingTapClickTime = 0
        return age >= 0 && age < tapDedupeWindow
    }

    /// Resets tap-dedupe state (used in unit tests).
    static func resetTapDedupeForTesting() {
        stateLock.lock()
        pendingTapClickTime = 0
        lastToggleTime = 0
        stateLock.unlock()
    }

    /// Records a tap-handled click timestamp (exposed for unit tests).
    static func recordTapHandledForTesting(at time: TimeInterval) {
        stateLock.lock()
        pendingTapClickTime = time
        stateLock.unlock()
    }

    /// Ultra-low-latency path invoked directly on the dedicated `.userInteractive` `CGEventTap`
    /// thread at `leftMouseDown` — before WindowServer / `MenuBarAgent` finishes delivering the
    /// click to AppKit's `NSStatusBarWindow`.
    ///
    /// Returns `true` if the click was verified against a visible, unobstructed menu bar and
    /// toggled synchronously; returns `false` to let AppKit handle the click normally.
    @discardableResult
    static func handleTapPrimaryClick(at point: CGPoint,
                                      ownPID: Int32,
                                      animation: NotificationCenterAnimation = .slide) -> Bool {
        #if MAS_HELPER
        return false
        #else
        guard isTrustedFast else { return false }
        let context = inspectClickContext(at: point, ownPID: ownPID)
        guard context.canTriggerFromTap else { return false }
        return toggle(wasOpenAtClick: context.notificationCenterOpen,
                      animation: animation,
                      fromTap: true)
        #endif
    }

    /// Opens Notification Center if closed, or closes it if already open.
    /// Posts synchronously (~0.14 ms) to eliminate dispatch-queue wake latency.
    /// Returns `false` if unavailable or untrusted so the caller can fall back to the panel.
    @discardableResult
    static func toggle(wasOpenAtClick: Bool? = nil,
                       animation: NotificationCenterAnimation = .slide,
                       fromTap: Bool = false) -> Bool {
        #if MAS_HELPER
        return false
        #else
        guard isTrustedFast else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        stateLock.lock()
        guard now - lastToggleTime >= toggleDebounce else {
            if fromTap { pendingTapClickTime = now }
            stateLock.unlock()
            return true
        }
        lastToggleTime = now
        if fromTap {
            pendingTapClickTime = now
        }
        stateLock.unlock()

        let currentlyOpen = wasOpenAtClick ?? isNotificationCenterOpen()
        let events = currentlyOpen
            ? NotificationCenterSwipe.closeEvents(style: animation)
            : NotificationCenterSwipe.openEvents(style: animation)
        guard let events else { return true }
        let companion = NotificationCenterSwipe.cachedCompanion ?? NotificationCenterSwipe.companion()
        for event in events {
            event.post(tap: .cgSessionEventTap)
            companion?.post(tap: .cgSessionEventTap)
        }
        return true
        #endif
    }
}
