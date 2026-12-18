import SwiftUI
import WidgetKit

// MARK: - Shared container

/// Adapts the split digital face to the system's Clear / Tinted glass styles (`.accented` /
/// `.vibrant` rendering modes or removed container background), keeping the opaque black/white
/// plate strictly inside `.containerBackground(for: .widget)` so accented iOS Home Screen tiles
/// never flatten to a solid white square.
private struct DigitalWidgetContainer: View {
    let date: Date
    let side: DigitalWidgetSide
    let use24Hour: Bool
    let dots: DigitalDotsMode
    let color: DigitalClockColor
    let appearance: WidgetAppearance

    @Environment(\.showsWidgetContainerBackground) private var showsContainerBackground
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var usesSystemGlass: Bool {
        !showsContainerBackground || renderingMode != .fullColor
    }

    var body: some View {
        DigitalWidgetView(
            date: date,
            side: side,
            use24Hour: use24Hour,
            dots: dots,
            color: color,
            appearance: appearance,
            usesSystemGlass: usesSystemGlass
        )
        .ignoresSafeArea()
        .containerBackground(for: .widget) {
            appearance.background
        }
    }
}

// MARK: - Digital Hour widget

struct DigitalHourEntry: TimelineEntry {
    let date: Date
    let use24Hour: Bool
    let dots: DigitalDotsMode
    let color: DigitalClockColor
    let appearance: WidgetAppearance
}

struct DigitalHourProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DigitalHourEntry {
        DigitalHourEntry(date: Date(), use24Hour: false, dots: .half,
                         color: .coral, appearance: .black)
    }

    func snapshot(for configuration: DigitalHourWidgetConfiguration,
                  in context: Context) async -> DigitalHourEntry {
        DigitalHourEntry(
            date: Date(),
            use24Hour: configuration.hourFormat.uses24Hour,
            dots: configuration.dots.mode,
            color: configuration.color,
            appearance: configuration.appearance
        )
    }

    /// One entry now plus the next 24 whole-hour boundaries (DST-safe), with `.atEnd` reload:
    /// the hour only changes at `:00`, so one reload per day keeps the clock exact without waste.
    func timeline(for configuration: DigitalHourWidgetConfiguration,
                  in context: Context) async -> Timeline<DigitalHourEntry> {
        let now = Date()
        let use24Hour = configuration.hourFormat.uses24Hour
        let dots = configuration.dots.mode
        let color = configuration.color
        let appearance = configuration.appearance
        let calendar = Calendar.current

        var entries = [DigitalHourEntry(date: now, use24Hour: use24Hour, dots: dots,
                                        color: color, appearance: appearance)]
        var cursor = now
        for _ in 0..<24 {
            let next = DialMath.nextHourBoundary(after: cursor, calendar: calendar)
            entries.append(DigitalHourEntry(date: next, use24Hour: use24Hour, dots: dots,
                                            color: color, appearance: appearance))
            cursor = next
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

struct DigitalHourWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DigitalHourWidget",
                               intent: DigitalHourWidgetConfiguration.self,
                               provider: DigitalHourProvider()) { entry in
            DigitalWidgetContainer(
                date: entry.date,
                side: .hour,
                use24Hour: entry.use24Hour,
                dots: entry.dots,
                color: entry.color,
                appearance: entry.appearance
            )
        }
        .contentMarginsDisabled()
        .configurationDisplayName("Digital Hour")
        .description("The hour in the digital clock style, with half or full colon dots.")
        .supportedFamilies([.systemSmall])
    }
}

// MARK: - Digital Minute widget

struct DigitalMinuteEntry: TimelineEntry {
    let date: Date
    let dots: DigitalDotsMode
    let color: DigitalClockColor
    let appearance: WidgetAppearance
}

struct DigitalMinuteProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DigitalMinuteEntry {
        DigitalMinuteEntry(date: Date(), dots: .half, color: .coral, appearance: .black)
    }

    func snapshot(for configuration: DigitalMinuteWidgetConfiguration,
                  in context: Context) async -> DigitalMinuteEntry {
        DigitalMinuteEntry(
            date: Date(),
            dots: configuration.dots.mode,
            color: configuration.color,
            appearance: configuration.appearance
        )
    }

    /// 61 entries: now plus the next 60 whole-minute boundaries with `.atEnd`, matching
    /// `HourProvider` so the minute stays exact without per-minute extension reloads.
    func timeline(for configuration: DigitalMinuteWidgetConfiguration,
                  in context: Context) async -> Timeline<DigitalMinuteEntry> {
        let now = Date()
        let firstMinute = now.addingTimeInterval(DialMath.secondsToNextMinute(after: now))
        let dots = configuration.dots.mode
        let color = configuration.color
        let appearance = configuration.appearance

        var entries = [DigitalMinuteEntry(date: now, dots: dots,
                                          color: color, appearance: appearance)]
        for minute in 0..<60 {
            let date = firstMinute.addingTimeInterval(Double(minute) * 60)
            entries.append(DigitalMinuteEntry(date: date, dots: dots,
                                              color: color, appearance: appearance))
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

struct DigitalMinuteWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DigitalMinuteWidget",
                               intent: DigitalMinuteWidgetConfiguration.self,
                               provider: DigitalMinuteProvider()) { entry in
            DigitalWidgetContainer(
                date: entry.date,
                side: .minute,
                use24Hour: false,
                dots: entry.dots,
                color: entry.color,
                appearance: entry.appearance
            )
        }
        .contentMarginsDisabled()
        .configurationDisplayName("Digital Minute")
        .description("The minutes in the digital clock style, paired with Digital Hour.")
        .supportedFamilies([.systemSmall])
    }
}
