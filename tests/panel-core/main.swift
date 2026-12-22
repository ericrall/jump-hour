import AppKit
import CoreGraphics
import Foundation

// The panel's pure logic: the hero's time strings, the two-month calendar grids and the
// placement maths. No AppKit, no SwiftUI — the view is checked by rendering it instead.

var failed = 0
var checked = 0

func check(_ condition: Bool, _ message: String) {
    checked += 1
    if !condition {
        print("FAIL \(message)")
        failed += 1
    }
}

func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool {
    abs(a - b) <= tolerance
}

let locale = Locale(identifier: "en_US_POSIX")
var calendar = Calendar(identifier: .gregorian)
calendar.locale = locale
calendar.timeZone = TimeZone(identifier: "UTC")!
calendar.firstWeekday = 1

/// Times of day are built in the current zone, because that is the zone the hero displays.
let localCalendar = Calendar(identifier: .gregorian)
func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
    localCalendar.date(from: DateComponents(year: year, month: month, day: day,
                                            hour: hour, minute: minute))!
}

// MARK: - The hero's time

let afternoon = date(2026, 12, 4, hour: 15, minute: 7)
let twelve = TimeFormat.hero(from: afternoon, use24Hour: false, locale: locale)
check(twelve.time == "3:07", "12-hour hero drops the leading zero (got \(twelve.time))")
check(twelve.meridiem == "PM", "12-hour hero keeps the meridiem (got \(twelve.meridiem ?? "nil"))")
let twentyFour = TimeFormat.hero(from: afternoon, use24Hour: true, locale: locale)
check(twentyFour.time == "15:07", "24-hour hero is zero-padded (got \(twentyFour.time))")
check(twentyFour.meridiem == nil, "24-hour hero has no meridiem")

let midnight = TimeFormat.hero(from: date(2026, 12, 4, hour: 0, minute: 0), use24Hour: false, locale: locale)
check(midnight.time == "12:00" && midnight.meridiem == "AM", "midnight is 12:00 AM")
let noon = TimeFormat.hero(from: date(2026, 12, 4, hour: 12, minute: 0), use24Hour: false, locale: locale)
check(noon.time == "12:00" && noon.meridiem == "PM", "noon is 12:00 PM")
let midnight24 = TimeFormat.hero(from: date(2026, 12, 4, hour: 0, minute: 0), use24Hour: true, locale: locale)
check(midnight24.time == "00:00", "24-hour midnight is 00:00")

// MARK: - Month grids

func grid(_ year: Int, _ month: Int, firstWeekday: Int = 1,
          today: Date? = nil) -> MonthGrid {
    var cal = calendar
    cal.firstWeekday = firstWeekday
    let start = cal.date(from: DateComponents(year: year, month: month, day: 1))!
    return MonthGrid.make(monthStart: start, calendar: cal, locale: locale,
                          today: today ?? start)
}

for (year, month, days) in [(2026, 4, 30), (2026, 7, 31), (2027, 2, 28), (2028, 2, 29)] {
    let monthGrid = grid(year, month)
    let filled = monthGrid.weeks.flatMap { $0 }.compactMap { $0 }
    check(filled.count == days, "\(year)-\(month) has \(days) days (got \(filled.count))")
    check(monthGrid.weeks.count == 6, "\(year)-\(month) has six week rows")
    check(monthGrid.weeks.allSatisfy { $0.count == 7 }, "\(year)-\(month) rows have seven cells")
    check(filled.map(\.day) == Array(1...days), "\(year)-\(month) days run 1…\(days)")
    check(monthGrid.weekdaySymbols.count == 7, "\(year)-\(month) has seven headings")
}

// April 2026 starts on a Wednesday: with Sunday first that is three blanks, with Monday first two.
let aprilSunday = grid(2026, 4, firstWeekday: 1)
let aprilMonday = grid(2026, 4, firstWeekday: 2)
check(aprilSunday.weeks[0].prefix(3).allSatisfy { $0 == nil }, "Sunday-first April starts with three blanks")
check(aprilSunday.weeks[0][3]?.day == 1, "Sunday-first April puts the 1st in the fourth column")
check(aprilMonday.weeks[0].prefix(2).allSatisfy { $0 == nil }, "Monday-first April starts with two blanks")
check(aprilMonday.weeks[0][2]?.day == 1, "Monday-first April puts the 1st in the third column")

// Locale headings rotate with the first weekday.
check(aprilSunday.weekdaySymbols.first == "S", "Sunday-first headings start with S")
check(aprilMonday.weekdaySymbols.first == "M", "Monday-first headings start with M")

// Today and weekends.
let today = date(2026, 4, 12)
let aprilToday = grid(2026, 4, today: today)
let allCells = aprilToday.weeks.flatMap { $0 }.compactMap { $0 }
check(allCells.filter(\.isToday).map(\.day) == [12], "only the 12th is today")
check(allCells.first { $0.day == 11 }?.isWeekend == true, "Saturday is a weekend")
check(allCells.first { $0.day == 13 }?.isWeekend == false, "Monday is not a weekend")

// The pair: current and next month, across the year boundary.
let pair = MonthGrid.pair(anchor: date(2026, 12, 15), offset: 0, calendar: calendar,
                          locale: locale, today: date(2026, 12, 15))
check(pair.count == 2, "the pair has two months")
check(pair[0].monthStart == calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!,
      "the first month is December 2026")
check(pair[1].monthStart == calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!,
      "the second month is January 2027")
check(pair[0].title.contains("December") && pair[0].title.contains("2026"), "December title")
check(pair[1].title.contains("January") && pair[1].title.contains("2027"), "January title")

let shifted = MonthGrid.pair(anchor: date(2026, 12, 15), offset: -1, calendar: calendar,
                             locale: locale, today: date(2026, 12, 15))
check(shifted[0].title.contains("November"), "offset -1 starts in November")
check(shifted[1].title.contains("December"), "offset -1 ends in December")

// MARK: - Panel placement

let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
let item = CGRect(x: 1180, y: 875, width: 34, height: 24)
let size = CGSize(width: 900, height: 640)

let placed = PanelPlacement.frame(itemFrame: item, screenFrame: screen,
                                  visibleFrame: visible, size: size)
check(placed.width == 900 && placed.height == 640, "the panel keeps its size when it fits")
check(abs(placed.maxX - item.maxX) < 0.001, "the panel is right-aligned with the item")
check(abs(placed.maxY - (item.minY - PanelPlacement.gap)) < 0.001, "the panel hangs below the item")
check(visible.contains(placed), "the panel stays inside the visible frame")

let leftItem = CGRect(x: 20, y: 875, width: 34, height: 24)
let leftPlaced = PanelPlacement.frame(itemFrame: leftItem, screenFrame: screen,
                                      visibleFrame: visible, size: size)
check(leftPlaced.minX >= visible.minX + PanelPlacement.margin - 0.001,
      "a panel that would run off the left edge is pushed in")
check(abs(leftPlaced.minX - (visible.minX + PanelPlacement.margin)) < 0.001,
      "the pushed-in panel sits exactly at the margin")

let huge = CGSize(width: 2000, height: 1200)
let clamped = PanelPlacement.frame(itemFrame: item, screenFrame: screen,
                                   visibleFrame: visible, size: huge)
check(clamped.width == visible.width - PanelPlacement.margin * 2, "an oversized panel is narrowed")
check(clamped.height == visible.height - PanelPlacement.margin * 2, "an oversized panel is shortened")
check(visible.contains(clamped), "a clamped panel stays inside the visible frame")

let tinyScreen = CGRect(x: 0, y: 0, width: 600, height: 400)
let tiny = PanelPlacement.frame(itemFrame: CGRect(x: 400, y: 380, width: 30, height: 20),
                                screenFrame: tinyScreen, visibleFrame: tinyScreen, size: size)
check(tiny.width == 600 - PanelPlacement.margin * 2, "a small screen narrows the panel")
check(tiny.height == 400 - PanelPlacement.margin * 2, "a small screen shortens the panel")
check(tinyScreen.contains(tiny), "the panel still fits a small screen")

// A second display to the left of the main one.
let secondScreen = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
let secondItem = CGRect(x: -100, y: 1055, width: 40, height: 25)
let second = PanelPlacement.frame(itemFrame: secondItem, screenFrame: secondScreen,
                                  visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055),
                                  size: size)
check(abs(second.maxX - secondItem.maxX) < 0.001, "the panel follows the item to another display")
check(second.minX >= -1920 + PanelPlacement.margin, "the panel stays on the second display")

// MARK: - A colour on a white disc

// Red, orange and pink as the app stores them (sRGB).
for (name, colour) in [("red", (1.0, 0.231, 0.188)), ("orange", (1.0, 0.584, 0.0)),
                       ("pink", (1.0, 0.176, 0.333)), ("yellow", (1.0, 0.8, 0.0))] {
    let dark = InkContrast.darkened(red: colour.0, green: colour.1, blue: colour.2)
    let contrast = InkContrast.contrastOnWhite(red: dark.red, green: dark.green, blue: dark.blue)
    check(contrast >= 3.0, "\(name) on a white disc reaches 3:1 (got \(contrast))")
    let plain = InkContrast.contrastOnWhite(red: colour.0, green: colour.1, blue: colour.2)
    check(plain < contrast, "\(name) on a white disc is darkened to gain contrast")
    check(InkContrast.luminance(red: dark.red, green: dark.green, blue: dark.blue)
          < InkContrast.luminance(red: colour.0, green: colour.1, blue: colour.2),
          "\(name) keeps its hue but loses luminance")
}

// MARK: - Notification Center field-4205 swipe payloads

check(NotificationCenterSwipe.fixed1616(1.0) == 65536, "fixed1616(1.0) is 65536")
check(NotificationCenterSwipe.fixed1616(-1.0) == -65536, "fixed1616(-1.0) is -65536")
check(NotificationCenterSwipe.fixed1616(0.0) == 0, "fixed1616(0.0) is 0")
check(NotificationCenterSwipe.fixed1616(1e-8) == 1, "tiny positive value stays non-zero")
check(NotificationCenterSwipe.fixed1616(-1e-8) == -1, "tiny negative value stays non-zero")

let beganPayload = NotificationCenterSwipe.iohidPayload(
    phase: NotificationCenterSwipe.phaseBegan,
    progress: 1.0,
    velocityX: 0,
    timestamp: 0x1122334455667788,
    motion: NotificationCenterSwipe.motionFromRightEdge
)
check(beganPayload.count == 68, "Began FluidTouchGesture payload is 68 bytes (got \(beganPayload.count))")
check(beganPayload[24] == 1, "Began payload has 1 event")
check(beganPayload[32] == 27, "Payload event type is 27 (FluidTouchGesture)")
check(beganPayload[39] == 1, "Began phase sits in high byte of options")
check(beganPayload[60] == 9, "Open motion is 9 (FromRightEdge)")
check(beganPayload[62] == 1, "Flavor is 1 (NotificationCenterPrimary)")

let endedPayload = NotificationCenterSwipe.iohidPayload(
    phase: NotificationCenterSwipe.phaseEnded,
    progress: 1.0,
    velocityX: -9999,
    timestamp: 0x1122334455667788,
    motion: NotificationCenterSwipe.motionFromRightEdge
)
check(endedPayload.count == 96, "Ended FluidTouchGesture payload includes 28-byte velocity child (got \(endedPayload.count))")
check(endedPayload[24] == 2, "Ended payload has 2 events")
check(endedPayload[39] == 4, "Ended phase sits in high byte of options")
check(endedPayload[68] == 28 && endedPayload[72] == 9 && endedPayload[80] == 1,
      "Velocity child is size 28, type 9, depth 1")

check(NotificationCenterSwipe.appendPayload(Data([0, 0, 0, 1]), beganPayload) == nil,
      "appendPayload rejects unexpected CGEvent header")
if let wrapped = NotificationCenterSwipe.appendPayload(Data([0, 0, 0, 2]), beganPayload) {
    check(wrapped.count == 4 + 4 + 68, "appendPayload adds 4-byte TLV header + payload")
    check(wrapped[4] == 0x00 && wrapped[5] == 0x44, "big-endian length 68 (0x0044)")
    check(wrapped[6] == 0x10 && wrapped[7] == 0x6D, "big-endian field id 4205 (0x106D)")
} else {
    check(false, "appendPayload accepts [0, 0, 0, 2] header")
}

if let openSlide = NotificationCenterSwipe.openEvents(style: .slide, now: 123456) {
    check(openSlide.count == 3, "openEvents(.slide) builds 3 phases")
    let phases = openSlide.map { $0.getIntegerValueField(CGEventField(rawValue: 132)!) }
    check(phases == [1, 2, 4], "openEvents(.slide) phases are Began, Changed, Ended")
    check(openSlide.allSatisfy { $0.getIntegerValueField(CGEventField(rawValue: 55)!) == 31 },
          "openEvents(.slide) use CGEventType 31")
    check(openSlide.allSatisfy { $0.getIntegerValueField(CGEventField(rawValue: 110)!) == 27 },
          "openEvents(.slide) use IOHID type 27")
    check(openSlide.allSatisfy { $0.getIntegerValueField(CGEventField(rawValue: 123)!) == 9 },
          "openEvents(.slide) use motion 9 (FromRightEdge)")
    check(near(openSlide[0].getDoubleValueField(CGEventField(rawValue: 124)!), 0.01, 1e-4)
          && near(openSlide[1].getDoubleValueField(CGEventField(rawValue: 124)!), 0.05, 1e-4)
          && near(openSlide[2].getDoubleValueField(CGEventField(rawValue: 124)!), 0.10, 1e-4),
          "openEvents(.slide) ramps progress 0.01 -> 0.05 -> 0.10")
    check(near(openSlide[2].getDoubleValueField(CGEventField(rawValue: 129)!), 20),
          "openEvents(.slide) Ended velocityX is +20 for critically-damped glide")
} else {
    check(false, "openEvents(.slide) builds valid CGEvents")
}

if let openSnap = NotificationCenterSwipe.openEvents(style: .snap, now: 123456) {
    check(openSnap.count == 3, "openEvents(.snap) builds 3 phases")
    check(openSnap.allSatisfy { near($0.getDoubleValueField(CGEventField(rawValue: 124)!), 1.0) },
          "openEvents(.snap) places progress at 1.0")
    check(near(openSnap[2].getDoubleValueField(CGEventField(rawValue: 129)!), 0),
          "openEvents(.snap) Ended velocityX is 0 for instant rest without spring overshoot")
} else {
    check(false, "openEvents(.snap) builds valid CGEvents")
}

if let closeSlide = NotificationCenterSwipe.closeEvents(style: .slide, now: 123456) {
    check(closeSlide.count == 3, "closeEvents(.slide) builds 3 phases")
    check(closeSlide.allSatisfy { $0.getIntegerValueField(CGEventField(rawValue: 123)!) == 1 },
          "closeEvents(.slide) use motion 1 (HorizontalX)")
    check(near(closeSlide[2].getDoubleValueField(CGEventField(rawValue: 129)!), 35),
          "closeEvents(.slide) Ended velocityX is +35")
} else {
    check(false, "closeEvents(.slide) builds valid CGEvents")
}

if let closeSnap = NotificationCenterSwipe.closeEvents(style: .snap, now: 123456) {
    check(closeSnap.count == 3, "closeEvents(.snap) builds 3 phases")
    check(closeSnap.allSatisfy { $0.getIntegerValueField(CGEventField(rawValue: 123)!) == 1 },
          "closeEvents(.snap) use motion 1 (HorizontalX)")
    check(near(closeSnap[2].getDoubleValueField(CGEventField(rawValue: 129)!), 9999),
          "closeEvents(.snap) Ended velocityX is +9999")
} else {
    check(false, "closeEvents(.snap) builds valid CGEvents")
}

if let comp = NotificationCenterSwipe.companion() {
    check(comp.getIntegerValueField(CGEventField(rawValue: 55)!) == 29, "companion uses CGEventType 29")
} else {
    check(false, "companion builds valid CGEvent")
}

// MARK: - StatusItemCommandClick state machine

let hitRect = StatusItemCommandClick.cgRect(
    fromAppKit: CGRect(x: 1268, y: 848, width: 32, height: 30),
    primaryScreenHeight: 878
)
check(hitRect == CGRect(x: 1268, y: 0, width: 32, height: 30),
      "AppKit menu-bar rect converts to top-left CG coords (got \(hitRect))")

// External display sitting above primary display (AppKit y = 878..1958, bar height 25).
let upperHit = StatusItemCommandClick.cgRect(
    fromAppKit: CGRect(x: 1800, y: 1933, width: 32, height: 25),
    primaryScreenHeight: 878
)
check(upperHit == CGRect(x: 1800, y: -1080, width: 32, height: 25),
      "Upper display menu-bar rect converts to negative CG y (got \(upperHit))")

var cmdClick = StatusItemCommandClick()
// Stationary ⌘-click inside icon opens panel when closed.
cmdClick.mouseDown(at: CGPoint(x: 1284, y: 15), hasCommand: true, inHitRects: [hitRect], panelOpen: false)
cmdClick.mouseDragged(to: CGPoint(x: 1285, y: 16))
check(cmdClick.mouseUp(at: CGPoint(x: 1285, y: 16)) == .openPanel,
      "stationary ⌘-click opens panel")

// Stationary ⌘-click when panel is already open closes it (never re-opens).
cmdClick.mouseDown(at: CGPoint(x: 1284, y: 15), hasCommand: true, inHitRects: [hitRect], panelOpen: true)
check(cmdClick.mouseUp(at: CGPoint(x: 1284, y: 15)) == .closePanel,
      "stationary ⌘-click while open closes panel")

// ⌘-drag (>= 4pt) reorders menu bar and does NOT open panel.
cmdClick.mouseDown(at: CGPoint(x: 1284, y: 15), hasCommand: true, inHitRects: [hitRect], panelOpen: false)
cmdClick.mouseDragged(to: CGPoint(x: 1270, y: 15))
check(cmdClick.mouseUp(at: CGPoint(x: 1270, y: 15)) == .none,
      "⌘-drag does not open panel")

// Plain click (no ⌘) or ⌘-click outside icon is ignored.
cmdClick.mouseDown(at: CGPoint(x: 1284, y: 15), hasCommand: false, inHitRects: [hitRect], panelOpen: false)
check(cmdClick.mouseUp(at: CGPoint(x: 1284, y: 15)) == .none,
      "plain click is ignored by command-click tracker")
cmdClick.mouseDown(at: CGPoint(x: 400, y: 400), hasCommand: true, inHitRects: [hitRect], panelOpen: false)
check(cmdClick.mouseUp(at: CGPoint(x: 400, y: 400)) == .none,
      "⌘-click outside icon is ignored")

// MARK: - StatusItemClickContext & tap deduplication

let menubarWin = StatusItemClickWindow(
    ownerPID: 627, ownerName: "Window Server", windowName: "Menubar",
    layer: 24, bounds: CGRect(x: 0, y: 0, width: 1352, height: 29)
)
let statusIndicatorWin = StatusItemClickWindow(
    ownerPID: 627, ownerName: "Window Server", windowName: "StatusIndicator",
    layer: 2_147_483_630, bounds: CGRect(x: 1250, y: 0, width: 40, height: 29)
)
let ownOverlayWin = StatusItemClickWindow(
    ownerPID: 793, ownerName: "jump hour", windowName: "",
    layer: 26, bounds: CGRect(x: 1258, y: 0, width: 32, height: 30)
)
let ncDrawerWin = StatusItemClickWindow(
    ownerPID: 1180, ownerName: "Notification Center", windowName: "Notification Center",
    layer: 23, bounds: CGRect(x: 0, y: 0, width: 1352, height: 878)
)
let popupMenuWin = StatusItemClickWindow(
    ownerPID: 555, ownerName: "Safari", windowName: "",
    layer: 101, bounds: CGRect(x: 1200, y: 0, width: 200, height: 300)
)
let desktopWidgetWin = StatusItemClickWindow(
    ownerPID: 1180, ownerName: "Notification Center", windowName: "",
    layer: -2147483623, bounds: CGRect(x: 0, y: 0, width: 400, height: 400)
)

// Normal visible menu bar with NC closed (including bottom edge of 30pt icon over 29pt bar).
let ctxClosed = NotificationCenterControl.evaluateClickContext(
    at: CGPoint(x: 1274, y: 29.5),
    windows: [statusIndicatorWin, ownOverlayWin, menubarWin, desktopWidgetWin],
    ownPID: 793,
    ncPIDs: [1180]
)
check(ctxClosed.canTriggerFromTap, "visible menu bar with own overlay & status indicator allows tap trigger")
check(!ctxClosed.notificationCenterOpen, "negative-layer desktop widget does not count as open NC")

// Visible menu bar with NC open.
let ctxOpen = NotificationCenterControl.evaluateClickContext(
    at: CGPoint(x: 1274, y: 15),
    windows: [statusIndicatorWin, ownOverlayWin, menubarWin, ncDrawerWin],
    ownPID: 793,
    ncPIDs: [1180]
)
check(ctxOpen.canTriggerFromTap, "NC drawer (layer 23) below menu bar still allows tap close trigger")
check(ctxOpen.notificationCenterOpen, "layer-23 NC drawer is detected as open")

// Fullscreen / auto-hidden menu bar (no Menubar window at click point) blocks tap trigger.
let ctxHiddenBar = NotificationCenterControl.evaluateClickContext(
    at: CGPoint(x: 1274, y: 15),
    windows: [ownOverlayWin],
    ownPID: 793,
    ncPIDs: [1180]
)
check(!ctxHiddenBar.canTriggerFromTap, "missing Menubar window suppresses tap trigger (fullscreen/auto-hide safety)")

// Higher-layer popup/modal covering the click point blocks tap trigger.
let ctxOccluded = NotificationCenterControl.evaluateClickContext(
    at: CGPoint(x: 1274, y: 15),
    windows: [popupMenuWin, ownOverlayWin, menubarWin],
    ownPID: 793,
    ncPIDs: [1180]
)
check(!ctxOccluded.canTriggerFromTap, "higher-layer non-own window covering icon suppresses tap trigger")

// Tap deduplication suppresses immediate AppKit mouseDown once, then expires cleanly.
NotificationCenterControl.resetTapDedupeForTesting()
check(!NotificationCenterControl.consumeTapHandled(now: 100.0), "fresh state has no pending tap click")
NotificationCenterControl.recordTapHandledForTesting(at: 100.0)
check(NotificationCenterControl.consumeTapHandled(now: 100.015), "AppKit mouseDown 15ms later is deduplicated")
check(!NotificationCenterControl.consumeTapHandled(now: 100.030), "second consume returns false once cleared")
NotificationCenterControl.recordTapHandledForTesting(at: 200.0)
check(!NotificationCenterControl.consumeTapHandled(now: 200.5), "stale tap record beyond window expires")
NotificationCenterControl.resetTapDedupeForTesting()

print(checked == 0 ? "FAIL nothing was checked" : "checked \(checked) panel-core assertions")
if failed > 0 {
    print("\n\(failed) check(s) failed")
    exit(1)
}
print("all panel-core checks passed")
