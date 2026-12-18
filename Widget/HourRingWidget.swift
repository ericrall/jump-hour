import WidgetKit
import SwiftUI

/// The menu-bar app's face, as a real macOS widget (WidgetKit extension).
///
/// Widget code runs only while the system renders the widget, so the hand advances on
/// the widget's timeline (one entry a minute). `TimelineView` is a belt-and-braces
/// second source of updates for the minutes the system keeps it live.

struct HourEntry: TimelineEntry {
    let date: Date
    let use24Hour: Bool
    let appearance: WidgetAppearance
    let handStyle: HandStyle
    /// What the ring says: the minute in words ("fifteen"), or nothing when that option is off.
    /// Stable within the minute, so redrawing an entry never changes the text.
    let ringText: String
    let numeralDesign: NumeralDesign
}

struct HourProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> HourEntry {
        HourEntry(date: Date(), use24Hour: false, appearance: .black,
                  handStyle: .words, ringText: ringText(for: Date(), configuration: nil),
                  numeralDesign: .rounded)
    }

    func snapshot(for configuration: HourRingWidgetConfiguration, in context: Context) async -> HourEntry {
        let now = Date()
        return HourEntry(date: now, use24Hour: configuration.hourFormat.uses24Hour,
                         appearance: configuration.appearance, handStyle: configuration.handStyle,
                         ringText: ringText(for: now, configuration: configuration),
                         numeralDesign: configuration.numeralDesign)
    }

    /// What the ring says for a date: the minute in words ("fifteen", "o'clock" on the hour) or
    /// nothing at all. Locked on whenever `handStyle == .words`.
    private func ringText(for date: Date, configuration: HourRingWidgetConfiguration?) -> String {
        let showsWords = configuration?.handStyle == .words || (configuration?.minutesInWords ?? true)
        guard showsWords else { return "" }
        return TimeWords.minuteWords(Calendar.current.component(.minute, from: date))
    }

    /// One entry per minute for the next hour, each snapped to a minute boundary: the system
    /// advances the hand without running the extension, and because every entry lands on :00 the
    /// hand turns exactly when the system clock's minute changes, not at the seconds offset the
    /// timeline happened to be built at.
    func timeline(for configuration: HourRingWidgetConfiguration, in context: Context) async -> Timeline<HourEntry> {
        let now = Date()
        let use24Hour = configuration.hourFormat.uses24Hour
        let firstMinute = now.addingTimeInterval(DialMath.secondsToNextMinute(after: now))
        let appearance = configuration.appearance
        let handStyle = configuration.handStyle
        var entries = [HourEntry(date: now, use24Hour: use24Hour, appearance: appearance,
                                 handStyle: handStyle,
                                 ringText: ringText(for: now, configuration: configuration),
                                 numeralDesign: configuration.numeralDesign)]
        for minute in 0..<60 {
            let date = firstMinute.addingTimeInterval(Double(minute) * 60)
            entries.append(HourEntry(date: date, use24Hour: use24Hour, appearance: appearance,
                                     handStyle: handStyle,
                                     ringText: ringText(for: date, configuration: configuration),
                                     numeralDesign: configuration.numeralDesign))
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

/// Reads whether the system kept the app's plate. In Clear and Tinted Home Screen/desktop styles
/// (`widgetRenderingMode == .accented`) as well as Lock Screen / StandBy (`showsWidgetContainerBackground == false`),
/// WidgetKit replaces `.containerBackground(for: .widget)` with its own glass/tinted surface and
/// renders the foreground view via its alpha channel. Keeping the black/white plate strictly inside
/// `.containerBackground(for: .widget)` — with no opaque `.background(...)` on the content view —
/// avoids flattening the widget into a blank white square.
private struct WidgetFace: View {
    let entry: HourEntry
    @Environment(\.showsWidgetContainerBackground) private var showsContainerBackground
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.widgetFamily) private var family

    /// The lock-screen accessory: the system gives it a circle, a vibrant monochrome ink and no
    /// container background of its own. The Appearance option does not apply there.
    private var isAccessory: Bool {
        #if os(iOS)
        return family == .accessoryCircular
        #else
        return false
        #endif
    }

    private var usesSystemPlate: Bool {
        isAccessory || !showsContainerBackground || renderingMode != .fullColor
    }

    var body: some View {
        HourRingWidgetView(date: entry.date, use24Hour: entry.use24Hour,
                           appearance: entry.appearance, handStyle: entry.handStyle,
                           numeralDesign: entry.numeralDesign,
                           shape: isAccessory ? .circle : .square,
                           inkOverride: usesSystemPlate ? .primary : nil,
                           ringText: isAccessory ? nil : entry.ringText)
            .ignoresSafeArea()
            .containerBackground(for: .widget) {
                isAccessory ? Color.clear : entry.appearance.background
            }
    }
}

struct HourRingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "HourRingWidget",
                               intent: HourRingWidgetConfiguration.self,
                               provider: HourProvider()) { entry in
            WidgetFace(entry: entry)
        }
        .contentMarginsDisabled()
        .configurationDisplayName("jump hour")
        .description("The hour in the middle, the minute hand tracing the edge.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .accessoryCircular])
        #else
        .supportedFamilies([.systemSmall])
        #endif
    }
}

@main
struct HourRingWidgetBundle: WidgetBundle {
    var body: some Widget {
        HourRingWidget()
        CalendarDateWidget()
        DigitalTimeWidget()
        DigitalHourWidget()
        DigitalMinuteWidget()
    }
}
