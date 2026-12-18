import SwiftUI
import WidgetKit

struct CalendarDateEntry: TimelineEntry {
    let date: Date
    let appearance: WidgetAppearance
    let numeralDesign: NumeralDesign
}

struct CalendarDateProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CalendarDateEntry {
        CalendarDateEntry(date: Date(), appearance: .black, numeralDesign: .rounded)
    }

    func snapshot(for configuration: CalendarDateWidgetConfiguration,
                  in context: Context) async -> CalendarDateEntry {
        CalendarDateEntry(
            date: Date(),
            appearance: configuration.appearance,
            numeralDesign: configuration.numeralDesign
        )
    }

    /// One entry now plus the next 14 DST-safe local midnight boundaries with `.atEnd`, so the
    /// date flips right at 00:00 while waking the extension only once every two weeks.
    func timeline(for configuration: CalendarDateWidgetConfiguration,
                  in context: Context) async -> Timeline<CalendarDateEntry> {
        let now = Date()
        let calendar = Calendar.current
        let appearance = configuration.appearance
        let numeralDesign = configuration.numeralDesign

        var entries = [CalendarDateEntry(date: now, appearance: appearance,
                                         numeralDesign: numeralDesign)]
        var cursor = now
        for _ in 0..<14 {
            let next = DialMath.nextDayBoundary(after: cursor, calendar: calendar)
            entries.append(CalendarDateEntry(date: next, appearance: appearance,
                                             numeralDesign: numeralDesign))
            cursor = next
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

/// Keeps the opaque black/white plate strictly inside `.containerBackground(for: .widget)` and
/// switches ink to `.primary` in Clear/Tinted (`.accented`) or `.vibrant` system modes.
private struct CalendarDateContainer: View {
    let entry: CalendarDateEntry
    @Environment(\.showsWidgetContainerBackground) private var showsContainerBackground
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var usesSystemPlate: Bool {
        !showsContainerBackground || renderingMode != .fullColor
    }

    var body: some View {
        CalendarDateWidgetView(
            date: entry.date,
            appearance: entry.appearance,
            numeralDesign: entry.numeralDesign,
            inkOverride: usesSystemPlate ? .primary : nil
        )
        .ignoresSafeArea()
        .containerBackground(for: .widget) {
            entry.appearance.background
        }
    }
}

struct CalendarDateWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "CalendarDateWidget",
                               intent: CalendarDateWidgetConfiguration.self,
                               provider: CalendarDateProvider()) { entry in
            CalendarDateContainer(entry: entry)
        }
        .contentMarginsDisabled()
        .configurationDisplayName("Calendar Date")
        .description("The date in the middle, with the day at 12 o'clock and the month at 6 o'clock.")
        .supportedFamilies([.systemSmall])
    }
}
