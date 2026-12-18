import Foundation
import CoreGraphics

var failed = 0
func check(_ ok: Bool, _ name: String) {
    if ok {
        print("ok   \(name)")
    } else {
        print("FAIL \(name)")
        failed += 1
    }
}
func near(_ a: Double, _ b: Double, _ eps: Double = 1e-9) -> Bool { abs(a - b) < eps }

// ---- hour numeral ----
check(DialMath.hourText(hour: 0, use24Hour: false) == "12", "12h midnight is 12")
check(DialMath.hourText(hour: 12, use24Hour: false) == "12", "12h noon is 12")
check(DialMath.hourText(hour: 13, use24Hour: false) == "1", "12h 13:00 is 1")
check(DialMath.hourText(hour: 23, use24Hour: false) == "11", "12h 23:00 is 11")
check(DialMath.hourText(hour: 9, use24Hour: false) == "9", "12h 9 is unpadded")

check(DialMath.hourText(hour: 0, use24Hour: true) == "00", "24h midnight is 00")
check(DialMath.hourText(hour: 9, use24Hour: true) == "09", "24h 9 is zero-padded")
check(DialMath.hourText(hour: 13, use24Hour: true) == "13", "24h 13 is 13")
check(DialMath.hourText(hour: 23, use24Hour: true) == "23", "24h 23 is 23")
check(DialMath.hourText(hour: -1, use24Hour: true) == "23", "24h wraps negative hours")
check(DialMath.hourText(hour: 24, use24Hour: false) == "12", "24h value wraps in 12h mode")

// ---- minute text ----
check(DialMath.minuteText(minute: 0) == "00", "minute 0 is zero-padded 00")
check(DialMath.minuteText(minute: 5) == "05", "minute 5 is zero-padded 05")
check(DialMath.minuteText(minute: 30) == "30", "minute 30 is 30")
check(DialMath.minuteText(minute: 59) == "59", "minute 59 is 59")
check(DialMath.minuteText(minute: 60) == "00", "minute 60 wraps to 00")
check(DialMath.minuteText(minute: -1) == "59", "minute -1 wraps to 59")

// ---- minute angle ----
for minute in 0...59 {
    let fraction = DialMath.minuteFraction(minute: minute)
    let degrees = Double(DialMath.angle(forMinuteFraction: fraction)) * 180 / .pi
    check(near(degrees, Double(minute) * 6.0, 1e-6), "minute \(minute) -> \(minute * 6) degrees")
}
check(DialMath.minuteFraction(minute: 60) == 0, "minute 60 wraps to 0")
check(DialMath.minuteFraction(minute: -1) == 59.0 / 60.0, "minute -1 wraps to 59/60")

// ---- minute boundary scheduling ----
var cursor = Date(timeIntervalSince1970: 1_700_000_000)  // :20 past the minute
for step in 0..<200 {
    let next = DialMath.nextMinuteBoundary(after: cursor)
    let delta = next.timeIntervalSince(cursor)
    check(delta > 0 && delta <= 60.0001, "step \(step): boundary is in the future by <= 60 s (\(delta))")
    check(near(next.timeIntervalSince1970.truncatingRemainder(dividingBy: 60), 0, 1e-6),
          "step \(step): boundary is a whole minute")
    cursor = next
    
if failed > 0 { break }
}
let exact = Date(timeIntervalSince1970: 1_699_999_980)  // exactly on a boundary
// The widget's timeline is built from nextMinuteBoundary, so each entry lands on :00 and the
// hand turns when the system clock's minute changes.
let boundary = DialMath.nextMinuteBoundary(after: Date(timeIntervalSince1970: 1_700_000_000))
let midMinute = boundary.addingTimeInterval(17)
let firstEntry = DialMath.nextMinuteBoundary(after: midMinute)
check(firstEntry == boundary.addingTimeInterval(60),
      "widget timeline starts on the next minute boundary")
check(firstEntry.timeIntervalSince(midMinute) == 43, "the first entry waits out the partial minute")
check(boundary.addingTimeInterval(60 * 7).timeIntervalSince(boundary) == 420,
      "widget entries step exactly 60 s")

check(DialMath.nextMinuteBoundary(after: exact).timeIntervalSince(exact) == 60,
      "exactly on a boundary schedules the next one (+60 s), never a zero-delay loop")

// ---- hour boundary scheduling ----
var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(secondsFromGMT: 0)!
let midHour = utc.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 14, minute: 23, second: 17))!
let nextFromMid = DialMath.nextHourBoundary(after: midHour, calendar: utc)
let expected15 = utc.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 15, minute: 0, second: 0))!
check(nextFromMid == expected15, "mid-hour schedules the top of the next hour")

let exactHour = expected15
let expected16 = utc.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 16, minute: 0, second: 0))!
check(DialMath.nextHourBoundary(after: exactHour, calendar: utc) == expected16,
      "exact top-of-hour advances +1 hour, never a zero-delay loop")

let halfSecPastHour = expected15.addingTimeInterval(0.5)
check(DialMath.nextHourBoundary(after: halfSecPastHour, calendar: utc) == expected16,
      "fractional second past top-of-hour still advances strictly forward")

var hourCursor = midHour
for step in 0..<24 {
    let next = DialMath.nextHourBoundary(after: hourCursor, calendar: utc)
    let delta = next.timeIntervalSince(hourCursor)
    check(delta > 0 && delta <= 3600.0001, "hour step \(step): future by <= 3600 s")
    let comps = utc.dateComponents([.minute, .second], from: next)
    check(comps.minute == 0 && comps.second == 0, "hour step \(step): lands on :00:00")
    hourCursor = next
    if failed > 0 { break }
}

// ---- locale default ----
check(DialMath.localeUses24Hour(locale: Locale(identifier: "en_US")) == false, "en_US prefers 12-hour")
check(DialMath.localeUses24Hour(locale: Locale(identifier: "de_DE")) == true, "de_DE prefers 24-hour")
check(DialMath.localeUses24Hour(locale: Locale(identifier: "en_GB")) == true, "en_GB prefers 24-hour")


// ---- icon sizing: the larger icon is capped by the smallest tile in use ----
check(IconSizing.largeSide(ownTile: 22, replicaTiles: []) == 24,
      "one display allows the 24 pt larger icon")
check(IconSizing.largeSide(ownTile: 22, replicaTiles: [22]) == 22,
      "a second display caps the larger icon at the tile")
check(IconSizing.largeSide(ownTile: 22, replicaTiles: [22, 22]) == 22,
      "three displays cap it at the tile too")
check(IconSizing.largeSide(ownTile: 18, replicaTiles: []) == 22,
      "a short bar never makes the larger icon smaller than the standard")
check(IconSizing.largeSide(ownTile: 22, replicaTiles: [0]) == 24,
      "an empty replica list does not cap")

// ---- the numerals scale with the icon side ----
// A stub measurer: this suite stays free of AppKit and fonts, and the rules under test are the
// token scaling and the halo, not the typeface's metrics.
func circleNumeral(_ side: CGFloat, _ text: String) -> DialPlan {
    let tokens = DialMetrics.standard
    let face = DialFace(side: side, hourText: text, minuteFraction: 0.25, frame: .circle,
                        inkMode: .ink, hand: .stem, showsRing: true, tokens: tokens,
                        beadRadiusFraction: tokens.beadRadiusFraction,
                        measure: { text, size, two in (size * (two ? 0.9 : 0.55), size * 0.7) })
    return DialComposer.plan(face)
}
for side in [22.0, 23.0, 24.0] {
    check(near(Double(circleNumeral(CGFloat(side), "1").numeralSize), 0.615 * Double(side), 1e-9),
          "circle numeral at \(side) pt is 0.615 x side")
}
let ratio22 = circleNumeral(22, "1").numeralSize / 22
let ratio24 = circleNumeral(24, "1").numeralSize / 24
check(near(Double(ratio22), Double(ratio24), 1e-9), "numeral-to-side ratio is constant")


// ---- per-display overlay geometry ----
let iMac = CGRect(x: 0, y: 0, width: 2560, height: 1440)
let builtIn = CGRect(x: 593, y: -878, width: 1352, height: 878)

let single = OverlayGeometry.placements(screens: [iMac], barHeights: [30],
                                        itemRightGap: 188, itemLength: 32)
check(single.count == 1, "one placement per screen")
if let p = single.first {
    check(near(Double(p.iconSide), 26, 1e-9), "icon uses the bar's padding (30 - 4)")
    check(near(Double(p.frame.maxX), 2560 - 188, 1e-9), "right edge sits at the item's right edge")
    check(near(Double(p.frame.width), 32, 1e-9), "window covers the item slot")
    check(near(Double(p.frame.minY), 1410, 1e-9), "window covers the bar")
    check(near(Double(p.frame.maxY), 1440, 1e-9), "window ends at the screen top")
}

let dual = OverlayGeometry.placements(screens: [iMac, builtIn], barHeights: [30, 28.5],
                                      itemRightGap: 188, itemLength: 32)
check(dual.count == 2, "two displays, two placements")
if dual.count == 2 {
    check(near(Double(dual[0].iconSide), 26, 1e-9), "external gets the larger icon")
    check(near(Double(dual[1].iconSide), 24.5, 1e-9), "built-in keeps its own size")
    check(near(Double(dual[1].frame.maxX), 593 + 1352 - 188, 1e-9), "gap copied to the other bar")
    check(near(Double(dual[1].frame.minY), -28.5, 1e-9), "built-in bar height")
    check(near(Double(dual[1].frame.height), 28.5, 1e-9), "built-in window height is its bar")
}

let wide = OverlayGeometry.placement(screen: iMac, barHeight: 30, side: 28,
                                     itemRightGap: 100, itemLength: 10)
check(wide != nil && near(Double(wide!.frame.width), 32, 1e-9), "a wide icon widens the window")
check(wide != nil && near(Double(wide!.frame.maxX), 2560 - 100, 1e-9), "wide icon still right-aligned")

check(OverlayGeometry.placement(screen: iMac, barHeight: 0, side: 24,
                                itemRightGap: 0, itemLength: 32) == nil, "no bar, no window")
check(OverlayGeometry.placements(screens: [iMac, builtIn], barHeights: [30],
                                 itemRightGap: 0, itemLength: 32).count == 1,
      "a screen without a bar height is skipped")

// ---- per-display styles ----
let empty = DisplayStyle()
let merged = empty.resolved(side: 28, filled: true)
check(merged.side == 28 && merged.filled, "empty style inherits")
let custom = DisplayStyle(side: 24, filled: false)
let customResolved = custom.resolved(side: 28, filled: true)
check(customResolved.side == 24 && !customResolved.filled, "overrides win")
check(!custom.isEmpty && empty.isEmpty, "empty style is emptied")
let roundTrip = DisplayStyleStore.decode(DisplayStyleStore.encode(["A": custom, "B": DisplayStyle()]))
check(roundTrip["A"] == custom, "per-display style round-trips")

// ---- digit-count-aware numeral size ----
let oneDigit = circleNumeral(24.5, "1")
let twoDigit = circleNumeral(24.5, "12")
check(near(Double(oneDigit.numeralSize), 0.615 * 24.5, 1e-9),
      "one-digit numeral is 0.615 x side")
check(near(Double(twoDigit.numeralSize), 0.62 * 24.5, 1e-9),
      "two-digit numeral is 0.62 x side (condensed)")
check(twoDigit.numeralSize > oneDigit.numeralSize,
      "two digits are set bigger, in the condensed width, not smaller")
check(near(Double(twoDigit.halo), 0.17 * 0.62 * 24.5, 1e-9),
      "the halo scales with the two-digit font")
let theta = 0.25 * 2 * Double.pi
check(near(Double(twoDigit.hand?.base ?? 0), 0.24 * 24.5, 1e-9), "the hand starts at 0.24 x side")
// The hand stops at the ring's inner edge: a hand reaching past it covers the circle's stroke.
check(near(Double(twoDigit.handReach(CGFloat(theta))), (0.460 - 0.072 / 2) * 24.5, 1e-9),
      "the hand's cap stops at the ring's inner edge")
check(twoDigit.handReach(CGFloat(theta)) <= twoDigit.reach.ringRadius - twoDigit.reach.ringWidth / 2,
      "the hand never covers the ring")

// ---- arc layout ----
let arcWidths: [CGFloat] = [10, 10, 10, 10]
let arc = ArcTextLayout.place(widths: arcWidths, radius: 50, centerAngle: 0, maxSpan: .pi, ellipsisWidth: 8)
check(arc.angles.count == 4 && !arc.truncated, "a short string fits without truncation")
let arcMid = (arc.angles.first! + arc.angles.last!) / 2
check(near(Double(arcMid), 0, 1e-9), "the string's centre lands on the requested angle")
check(near(Double(arc.angles[1] - arc.angles[0]), 10.0 / 50.0, 1e-9), "glyph spacing is width over radius")
let bottom = ArcTextLayout.place(widths: [10, 10], radius: 50, centerAngle: .pi, maxSpan: .pi, ellipsisWidth: 8)
check(near(Double((bottom.angles.first! + bottom.angles.last!) / 2), Double.pi, 1e-9),
      "a greeting opposite the hand is centred there")
let clamped = ArcTextLayout.place(widths: [100, 100, 100], radius: 10, centerAngle: 0, maxSpan: 1, ellipsisWidth: 8)
check(clamped.truncated, "an overlong greeting is truncated")
check(clamped.angles.count == clamped.characters + 1, "the ellipsis gets its own slot")
check(Double(clamped.span) <= 1.0 + 1e-9, "the truncated arc stays inside its budget")

// ---- time in words ----
check(TimeWords.words(hour: 11, minute: 49, use24Hour: false) == "eleven forty-nine", "eleven forty-nine")
check(TimeWords.words(hour: 12, minute: 0, use24Hour: false) == "twelve o'clock", "twelve o'clock")
check(TimeWords.words(hour: 0, minute: 5, use24Hour: false) == "twelve oh-five", "twelve oh-five")
check(TimeWords.words(hour: 13, minute: 30, use24Hour: false) == "one thirty", "one thirty")
check(TimeWords.words(hour: 0, minute: 0, use24Hour: true) == "zero o'clock", "zero o'clock in 24-hour")
check(TimeWords.words(hour: 23, minute: 59, use24Hour: true) == "twenty-three fifty-nine", "twenty-three fifty-nine")
check(TimeWords.minuteWords(15) == "fifteen", "the ring names the minute alone: fifteen")
check(TimeWords.minuteWords(10) == "ten", "an exact ten")
check(TimeWords.minuteWords(20) == "twenty", "an exact twenty")
check(TimeWords.minuteWords(15) == "fifteen", "the teens")
check(TimeWords.minuteWords(9) == "oh-nine", "single digits get an oh")
check(TimeWords.hourWords(12, use24Hour: false) == "twelve", "noon is twelve in 12-hour")
check(TimeWords.hourWords(0, use24Hour: true) == "zero", "midnight is zero in 24-hour")

if failed > 0 {
    print("FAILED \(failed)")
    exit(1)
}
print("all dial-math checks passed")
