import Foundation

/// One month laid out as a calendar grid, independent of how it is drawn.
///
/// The panel shows the current month beside the next. The grid is pure data — a title, the
/// weekday headings rotated to the locale's first day, and weeks of optional cells — so the
/// layout rules (leading blanks, leap years, today, weekends) are unit-testable without a view.
struct MonthGrid: Equatable {
    struct Cell: Equatable {
        let day: Int
        let isToday: Bool
        let isWeekend: Bool
    }

    /// The month's first day, at midnight in the grid's calendar.
    let monthStart: Date
    /// "December 2026".
    let title: String
    /// Seven weekday headings, starting at the locale's first weekday.
    let weekdaySymbols: [String]
    /// Six weeks of seven cells; nil where the grid runs out of days.
    let weeks: [[Cell?]]

    /// The first day of the month containing `date`.
    static func monthStart(containing date: Date, calendar: Calendar) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    /// The month `offset` months from the one containing `date`.
    static func monthStart(offset: Int, from date: Date, calendar: Calendar) -> Date {
        let start = monthStart(containing: date, calendar: calendar)
        return calendar.date(byAdding: .month, value: offset, to: start) ?? start
    }

    static func make(monthStart: Date, calendar: Calendar, locale: Locale,
                     today: Date) -> MonthGrid {
        let days = calendar.range(of: .day, in: .month, for: monthStart) ?? 1..<29
        // Weekday of the first day, 1...7 with the calendar's own first weekday at 1.
        let firstWeekday = calendar.component(.weekday, from: monthStart)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7

        var cells: [Cell?] = Array(repeating: nil, count: leading)
        for day in days {
            guard let date = calendar.date(byAdding: .day, value: day - 1, to: monthStart) else { continue }
            cells.append(Cell(day: day,
                              isToday: calendar.isDate(date, inSameDayAs: today),
                              isWeekend: calendar.isDateInWeekend(date)))
        }
        while cells.count % 7 != 0 { cells.append(nil) }
        // Six weeks keeps both months the same height whatever day they start on.
        while cells.count < 42 { cells.append(nil) }

        let weeks = stride(from: 0, to: cells.count, by: 7).map { start in
            Array(cells[start..<start + 7])
        }

        let symbols = calendar.veryShortWeekdaySymbols
        let rotated = (0..<7).map { index in
            symbols[(calendar.firstWeekday - 1 + index) % 7]
        }
        return MonthGrid(monthStart: monthStart,
                         title: TimeFormat.monthTitle(from: monthStart, locale: locale,
                                                         timeZone: calendar.timeZone),
                         weekdaySymbols: rotated,
                         weeks: weeks)
    }

    /// The pair the panel shows: `anchor`'s month and the one after it (or `offset` months
    /// away, for the arrows).
    static func pair(anchor: Date, offset: Int, calendar: Calendar, locale: Locale,
                     today: Date) -> [MonthGrid] {
        [0, 1].map { step in
            let start = monthStart(offset: offset + step, from: anchor, calendar: calendar)
            return make(monthStart: start, calendar: calendar, locale: locale, today: today)
        }
    }
}
