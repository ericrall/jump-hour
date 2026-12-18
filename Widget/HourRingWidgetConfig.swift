import AppIntents
import SwiftUI
import WidgetKit

/// The widget's options, shown under "Edit Widget…" in the gallery.
enum HourFormat: String, AppEnum {
    case twelveHour
    case system

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Hour Format"

    static var caseDisplayRepresentations: [HourFormat: DisplayRepresentation] = [
        .twelveHour: DisplayRepresentation(title: "12-hour", subtitle: "1–12"),
        .system: DisplayRepresentation(title: "System", subtitle: "Follow your device’s clock"),
    ]

    /// The widget only draws the hour, so this is what the face needs.
    var uses24Hour: Bool {
        switch self {
        case .twelveHour: return false
        case .system: return DialMath.localeUses24Hour()
        }
    }
}

extension WidgetAppearance: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Appearance"

    static var caseDisplayRepresentations: [WidgetAppearance: DisplayRepresentation] = [
        .black: DisplayRepresentation(title: "Black", subtitle: "White ink on black"),
        .white: DisplayRepresentation(title: "White", subtitle: "Black ink on white"),
    ]
}

extension HandStyle: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Minute Hand"

    static var caseDisplayRepresentations: [HandStyle: DisplayRepresentation] = [
        .tapered: DisplayRepresentation(title: "Tapered", subtitle: "Wide at the digits, pointed at the edge"),
        .softTaper: DisplayRepresentation(title: "Soft Taper", subtitle: "Wide at the digits, a broad round tip"),
        .bar: DisplayRepresentation(title: "Bar", subtitle: "A uniform bar with round ends"),
        .dot: DisplayRepresentation(title: "Dot", subtitle: "A bead riding the outside edge"),
        .dash: DisplayRepresentation(title: "Dash", subtitle: "A short tick riding the outside edge"),
        .words: DisplayRepresentation(title: "Minutes in Words", subtitle: "Words centered at the minute position"),
    ]
}

extension NumeralDesign: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Font"

    static var caseDisplayRepresentations: [NumeralDesign: DisplayRepresentation] = [
        .standard: DisplayRepresentation(title: "Default", subtitle: "The system's typeface"),
        .rounded: DisplayRepresentation(title: "Rounded", subtitle: "SF Rounded"),
    ]
}

extension DigitalClockColor: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Colour"

    static var caseDisplayRepresentations: [DigitalClockColor: DisplayRepresentation] = [
        .coral: DisplayRepresentation(title: "Coral", subtitle: "The menu clock's default"),
        .red: DisplayRepresentation(title: "Red"),
        .orange: DisplayRepresentation(title: "Orange"),
        .yellow: DisplayRepresentation(title: "Yellow"),
        .green: DisplayRepresentation(title: "Green"),
        .mint: DisplayRepresentation(title: "Mint"),
        .teal: DisplayRepresentation(title: "Teal"),
        .blue: DisplayRepresentation(title: "Blue"),
        .indigo: DisplayRepresentation(title: "Indigo"),
        .purple: DisplayRepresentation(title: "Purple"),
        .pink: DisplayRepresentation(title: "Pink"),
        .monochrome: DisplayRepresentation(title: "Monochrome", subtitle: "White on black, black on white"),
    ]
}

extension ColonDots: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Dots"

    static var caseDisplayRepresentations: [ColonDots: DisplayRepresentation] = [
        .half: DisplayRepresentation(title: "Half", subtitle: "Left half on the right edge"),
        .full: DisplayRepresentation(title: "Full", subtitle: "Both dots inside the hour tile"),
        .topDot: DisplayRepresentation(title: "Top Dot", subtitle: "Top dot inside the hour tile"),
        .off: DisplayRepresentation(title: "Off", subtitle: "No dots on this tile"),
    ]
}

extension MinuteColonDots: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Dots"

    static var caseDisplayRepresentations: [MinuteColonDots: DisplayRepresentation] = [
        .half: DisplayRepresentation(title: "Half", subtitle: "Right half on the left edge"),
        .bottomDot: DisplayRepresentation(title: "Bottom Dot", subtitle: "Bottom dot inside the minute tile"),
        .off: DisplayRepresentation(title: "Off", subtitle: "No dots on this tile"),
    ]
}

extension DigitalSmallLayout: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Small Layout"

    static var caseDisplayRepresentations: [DigitalSmallLayout: DisplayRepresentation] = [
        .stacked: DisplayRepresentation(title: "Stacked", subtitle: "Large HH over MM for CarPlay & Home Screen"),
        .horizontal: DisplayRepresentation(title: "Horizontal", subtitle: "Single-row HH:MM with colon dots"),
    ]
}

struct HourRingWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "jump hour"
    static var description = IntentDescription("Choose how the hour is written on the widget.")

    @Parameter(title: "Hour Format", default: .twelveHour)
    var hourFormat: HourFormat

    @Parameter(title: "Appearance (home screen)", default: .black)
    var appearance: WidgetAppearance

    @Parameter(title: "Minute Hand", default: .words)
    var handStyle: HandStyle

    @Parameter(title: "Minutes in Words", default: true)
    var minutesInWords: Bool

    @Parameter(title: "Font", default: .rounded)
    var numeralDesign: NumeralDesign

    // When `Minute Hand` is `Minutes in Words`, the words ARE the minute hand (always locked on),
    // so the redundant `Minutes in Words` toggle is omitted from Edit Widget.
    static var parameterSummary: some ParameterSummary {
        When(\.$handStyle, .equalTo, .words) {
            Summary {
                \.$hourFormat
                \.$appearance
                \.$handStyle
                \.$numeralDesign
            }
        } otherwise: {
            Summary {
                \.$hourFormat
                \.$appearance
                \.$handStyle
                \.$minutesInWords
                \.$numeralDesign
            }
        }
    }
}

struct DigitalTimeWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Digital Time"
    static var description = IntentDescription("Configure the combined HH:MM digital clock widget.")

    @Parameter(title: "Hour Format", default: .twelveHour)
    var hourFormat: HourFormat

    @Parameter(title: "Small Layout", default: .stacked)
    var smallLayout: DigitalSmallLayout

    @Parameter(title: "Colour", default: .coral)
    var color: DigitalClockColor

    @Parameter(title: "Appearance", default: .black)
    var appearance: WidgetAppearance

    // Medium always uses the wide horizontal HH:MM layout, so only expose `Small Layout` on Small.
    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemSmall) {
            Summary {
                \.$hourFormat
                \.$smallLayout
                \.$color
                \.$appearance
            }
        } otherwise: {
            Summary {
                \.$hourFormat
                \.$color
                \.$appearance
            }
        }
    }
}

struct DigitalHourWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Digital Hour"
    static var description = IntentDescription("Configure the split digital hour widget.")

    @Parameter(title: "Hour Format", default: .twelveHour)
    var hourFormat: HourFormat

    @Parameter(title: "Dots", default: .half)
    var dots: ColonDots

    @Parameter(title: "Colour", default: .coral)
    var color: DigitalClockColor

    @Parameter(title: "Appearance", default: .black)
    var appearance: WidgetAppearance
}

struct DigitalMinuteWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Digital Minute"
    static var description = IntentDescription("Configure the split digital minute widget.")

    @Parameter(title: "Dots", default: .half)
    var dots: MinuteColonDots

    @Parameter(title: "Colour", default: .coral)
    var color: DigitalClockColor

    @Parameter(title: "Appearance", default: .black)
    var appearance: WidgetAppearance
}

struct CalendarDateWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Calendar Date"
    static var description = IntentDescription("Configure the calendar date widget.")

    @Parameter(title: "Appearance", default: .black)
    var appearance: WidgetAppearance

    @Parameter(title: "Font", default: .rounded)
    var numeralDesign: NumeralDesign
}

