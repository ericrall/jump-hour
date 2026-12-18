import Foundation

/// Time and date strings for the menu, the panel and the tooltip. Foundation only, so the
/// panel's pure tests can use it without AppKit.
enum TimeFormat {
    /// `DateFormatter` obeys the *system* "24-hour time" switch and silently rewrites a
    /// forced `h:mm a` pattern to `HH:mm` when it is on (this Mac has it on). The ICU
    /// `hours` keyword on the locale pins the formatter to the app's own preference.
    static func locale(_ base: Locale, use24Hour: Bool) -> Locale {
        let keyword = "hours=\(use24Hour ? "h23" : "h12")"
        let id = base.identifier
        return Locale(identifier: id.contains("@") ? "\(id);\(keyword)" : "\(id)@\(keyword)")
    }

    static func string(from date: Date, use24Hour: Bool, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = self.locale(locale, use24Hour: use24Hour)
        formatter.dateFormat = use24Hour ? "HH:mm" : "h:mm a"
        return formatter.string(from: date)
    }

    /// The menu panel's hero: `12:30` plus the meridiem kept separate so the digits can be set
    /// large and the meridiem small beside them.
    static func hero(from date: Date, use24Hour: Bool, locale: Locale = .current) -> (time: String, meridiem: String?) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        if use24Hour {
            return (String(format: "%02d:%02d", hour, minute), nil)
        }
        let displayHour = hour % 12 == 0 ? 12 : hour % 12
        let meridiem = DateFormatter()
        meridiem.locale = locale
        let symbol = hour < 12 ? meridiem.amSymbol : meridiem.pmSymbol
        return (String(format: "%d:%02d", displayHour, minute), symbol)
    }

    /// "Friday, November 27" — the menu header's date line.
    static func longDay(from date: Date, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter.string(from: date)
    }

    static func day(from date: Date, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter.string(from: date)
    }

    /// "December 2026" — a calendar month's title. The time zone follows the calendar the grid
    /// was built in, so a month start at UTC midnight is not titled with the month before it.
    static func monthTitle(from date: Date, locale: Locale = .current,
                           timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMMy")
        return formatter.string(from: date)
    }
}
