import Foundation
import CoreGraphics

/// Pure time → dial mapping. No AppKit, so the test harness can compile it alone.
enum DialMath {
    /// The number that goes in the middle of the dial.
    ///
    /// 12-hour: 1...12 (midnight and noon are both "12").
    /// 24-hour: 00...23, zero-padded so the numeral never changes width mid-day.
    static func hourText(hour: Int, use24Hour: Bool) -> String {
        let h = ((hour % 24) + 24) % 24
        if use24Hour {
            return String(format: "%02d", h)
        }
        let twelve = h % 12
        return String(twelve == 0 ? 12 : twelve)
    }

    static func hour(from date: Date, calendar: Calendar = .current) -> Int {
        calendar.component(.hour, from: date)
    }

    static func minute(from date: Date, calendar: Calendar = .current) -> Int {
        calendar.component(.minute, from: date)
    }

    /// Two-digit zero-padded minute text ("00"..."59").
    static func minuteText(minute: Int) -> String {
        let m = ((minute % 60) + 60) % 60
        return String(format: "%02d", m)
    }

    /// Where the minute hand points, as a fraction of the full circle: 0 at 12 o'clock.
    static func minuteFraction(minute: Int) -> CGFloat {
        CGFloat(((minute % 60) + 60) % 60) / 60
    }

    /// Clockwise radians from 12 o'clock. The dial is snapped: whole minutes only.
    static func angle(forMinuteFraction fraction: CGFloat) -> CGFloat {
        fraction * 2 * .pi
    }

    /// The next whole-minute boundary strictly after `date`.
    ///
    /// Anchored to epoch minutes rather than to the previous fire time, so a late
    /// timer or a clock change can never accumulate drift.
    static func nextMinuteBoundary(after date: Date) -> Date {
        let seconds = date.timeIntervalSince1970
        let next = (seconds / 60).rounded(.down) * 60 + 60
        return Date(timeIntervalSince1970: next)
    }

    /// The next whole-hour boundary strictly after `date`, DST-safe in `calendar`.
    static func nextHourBoundary(after date: Date, calendar: Calendar = .current) -> Date {
        let components = DateComponents(minute: 0, second: 0, nanosecond: 0)
        if let next = calendar.nextDate(after: date, matching: components,
                                        matchingPolicy: .nextTime),
           next > date {
            return next
        }
        let seconds = date.timeIntervalSince1970
        let next = (seconds / 3600).rounded(.down) * 3600 + 3600
        return Date(timeIntervalSince1970: next)
    }

    /// The next local midnight strictly after `date`, DST-safe in `calendar`.
    static func nextDayBoundary(after date: Date, calendar: Calendar = .current) -> Date {
        let startOfToday = calendar.startOfDay(for: date)
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday),
           tomorrow > date {
            return calendar.startOfDay(for: tomorrow)
        }
        return date.addingTimeInterval(86_400)
    }

    /// Unpadded day-of-month string ("1"..."31") for the calendar date widget.
    static func dayNumberText(from date: Date, calendar: Calendar = .current) -> String {
        String(calendar.component(.day, from: date))
    }

    /// Lowercase full weekday name ("monday"..."sunday") matching the minutes-in-words style.
    static func weekdayWord(from date: Date, calendar: Calendar = .current,
                            locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEEE"
        return formatter.string(from: date).lowercased(with: locale)
    }

    /// Lowercase full month name ("january"..."december") matching the minutes-in-words style.
    static func monthWord(from date: Date, calendar: Calendar = .current,
                          locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MMMM"
        return formatter.string(from: date).lowercased(with: locale)
    }

    static func secondsToNextMinute(after date: Date) -> TimeInterval {
        nextMinuteBoundary(after: date).timeIntervalSince(date)
    }

    /// Locale's preference for a 24-hour clock, from the same template the system clock uses.
    static func localeUses24Hour(locale: Locale = .current) -> Bool {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "h a"
        return !format.contains("a")
    }
}
