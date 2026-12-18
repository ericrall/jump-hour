import AppKit
import CoreGraphics
import Foundation

/// Pure field-4205 `FluidTouchGesture` synthesizer for opening and closing macOS Notification
/// Center without revealing the hidden system clock or linking any private frameworks.
///
/// Verified empirically on macOS 27.3 (26C60) while `MBAssessmentModeAssertion` (`Hide System
/// Clock`) is active:
/// - **Open**: `CGEventType 31`, IOHID type `27` (`FluidTouchGesture`), motion `9`
///   (`kIOHIDGestureMotionFromRightEdge`), flavor `1` (`NotificationCenterPrimary`), progress `1.0`,
///   exit velocity `-9999` on `Ended`, paired with an empty `CGEventType 29` companion on
///   `.cgSessionEventTap`.
/// - **Close**: same gesture family with motion `1` (`kIOHIDGestureMotionHorizontalX`), progress
///   `1.0`, exit velocity `+9999` on `Ended`.
///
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

    /// Three-event instant right-edge swipe left (`Began`, `Changed`, `Ended`) that opens
    /// Notification Center. Nothing is posted here.
    static func openEvents(now: UInt64 = mach_absolute_time()) -> [CGEvent]? {
        var out: [CGEvent] = []
        out.reserveCapacity(3)
        for phase in [phaseBegan, phaseChanged, phaseEnded] {
            let velocity: Double = phase == phaseEnded ? -9999 : 0
            guard let ev = event(phase: phase, progress: 1.0, velocityX: velocity,
                                 motion: motionFromRightEdge, now: now) else {
                return nil
            }
            out.append(ev)
        }
        return out
    }

    /// Three-event horizontal swipe right (`Began`, `Changed`, `Ended`) that closes an open
    /// Notification Center drawer. Nothing is posted here.
    static func closeEvents(now: UInt64 = mach_absolute_time()) -> [CGEvent]? {
        var out: [CGEvent] = []
        out.reserveCapacity(3)
        for phase in [phaseBegan, phaseChanged, phaseEnded] {
            let velocity: Double = phase == phaseEnded ? 9999 : 0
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

/// Toggles macOS Notification Center via synthetic field-4205 `FluidTouchGesture` trackpad edge
/// swipes so `Hide System Clock` stays continuously active and Apple's clock never flashes.
enum NotificationCenterControl {
    private static let postQueue = DispatchQueue(label: "com.theralls.hourring.ncswipe",
                                                 qos: .userInteractive)
    private static var lastToggleTime: TimeInterval = 0
    private static let toggleDebounce: TimeInterval = 0.25

    /// Only the direct build can post system CGEvents; the App Store sandbox cannot.
    static var isAvailable: Bool {
        #if MAS_HELPER
        return false
        #else
        return true
        #endif
    }

    /// True once Accessibility / PostEvent permission has been granted to `jump hour`.
    static var isTrusted: Bool {
        #if MAS_HELPER
        return false
        #else
        return CGPreflightPostEventAccess()
        #endif
    }

    @discardableResult
    static func requestAccess() -> Bool {
        #if MAS_HELPER
        return false
        #else
        return CGRequestPostEventAccess()
        #endif
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Checks whether Notification Center's drawer is currently visible on screen by matching
    /// `com.apple.notificationcenterui`'s PID and requiring a positive window layer (Desktop
    /// widgets live at negative layers and are ignored).
    static func isNotificationCenterOpen() -> Bool {
        #if MAS_HELPER
        return false
        #else
        let ncPids = Set(
            NSRunningApplication
                .runningApplications(withBundleIdentifier: "com.apple.notificationcenterui")
                .map { $0.processIdentifier }
        )
        guard !ncPids.isEmpty else { return false }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        return list.contains { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  ncPids.contains(pid) else { return false }
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            return layer > 0
        }
        #endif
    }

    /// Opens Notification Center if closed, or closes it if already open.
    /// Returns `false` if unavailable or untrusted so the caller can fall back to the panel.
    @discardableResult
    static func toggle(wasOpenAtClick: Bool? = nil) -> Bool {
        #if MAS_HELPER
        return false
        #else
        guard isTrusted else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastToggleTime >= toggleDebounce else { return true }
        lastToggleTime = now

        let currentlyOpen = wasOpenAtClick ?? isNotificationCenterOpen()
        postQueue.async {
            let events = currentlyOpen
                ? NotificationCenterSwipe.closeEvents()
                : NotificationCenterSwipe.openEvents()
            guard let events else { return }
            for event in events {
                event.post(tap: .cgSessionEventTap)
                NotificationCenterSwipe.companion()?.post(tap: .cgSessionEventTap)
            }
        }
        return true
        #endif
    }
}
