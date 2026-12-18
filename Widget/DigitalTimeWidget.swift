import SwiftUI
import WidgetKit

struct DigitalTimeEntry: TimelineEntry {
    let date: Date
    let use24Hour: Bool
    let smallLayout: DigitalSmallLayout
    let color: DigitalClockColor
    let appearance: WidgetAppearance
}

struct DigitalTimeProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DigitalTimeEntry {
        DigitalTimeEntry(date: Date(), use24Hour: false, smallLayout: .stacked,
                         color: .coral, appearance: .black)
    }

    func snapshot(for configuration: DigitalTimeWidgetConfiguration,
                  in context: Context) async -> DigitalTimeEntry {
        DigitalTimeEntry(
            date: Date(),
            use24Hour: configuration.hourFormat.uses24Hour,
            smallLayout: configuration.smallLayout,
            color: configuration.color,
            appearance: configuration.appearance
        )
    }

    /// 61 entries: now plus the next 60 whole-minute boundaries with `.atEnd` so the clock stays
    /// minute-exact across iPhone, CarPlay, StandBy, and macOS without per-minute extension reloads.
    func timeline(for configuration: DigitalTimeWidgetConfiguration,
                  in context: Context) async -> Timeline<DigitalTimeEntry> {
        let now = Date()
        let use24Hour = configuration.hourFormat.uses24Hour
        let firstMinute = now.addingTimeInterval(DialMath.secondsToNextMinute(after: now))
        var entries = [DigitalTimeEntry(
            date: now,
            use24Hour: use24Hour,
            smallLayout: configuration.smallLayout,
            color: configuration.color,
            appearance: configuration.appearance
        )]
        for minute in 0..<60 {
            let date = firstMinute.addingTimeInterval(Double(minute) * 60)
            entries.append(DigitalTimeEntry(
                date: date,
                use24Hour: use24Hour,
                smallLayout: configuration.smallLayout,
                color: configuration.color,
                appearance: configuration.appearance
            ))
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

private struct DigitalTimeContainer: View {
    let entry: DigitalTimeEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var showsContainerBackground
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var usesSystemGlass: Bool {
        !showsContainerBackground || renderingMode != .fullColor
    }

    private var effectiveLayout: DigitalSmallLayout {
        family == .systemMedium ? .horizontal : entry.smallLayout
    }

    var body: some View {
        DigitalTimeView(
            date: entry.date,
            use24Hour: entry.use24Hour,
            layoutMode: effectiveLayout,
            color: entry.color,
            appearance: entry.appearance,
            usesSystemGlass: usesSystemGlass
        )
        .ignoresSafeArea()
        .containerBackground(for: .widget) {
            entry.appearance.background
        }
    }
}

/// Combined `HH:MM` digital clock widget supporting both `.systemSmall` (ideal for single-stack
/// CarPlay dashboards and compact Home Screen tiles) and `.systemMedium` (wide hero `HH:MM` with
/// pearl colon orbs).
struct DigitalTimeWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DigitalTimeWidget",
                               intent: DigitalTimeWidgetConfiguration.self,
                               provider: DigitalTimeProvider()) { entry in
            DigitalTimeContainer(entry: entry)
        }
        .contentMarginsDisabled()
        .configurationDisplayName("Digital Time")
        .description("Full HH:MM digital clock for CarPlay, Home Screen, StandBy, and Desktop.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
