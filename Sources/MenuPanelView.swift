import AppKit
import SwiftUI

enum MenuPanelLayout {
    static let size = CGSize(width: 856, height: 600)
    static let minimumHeight: CGFloat = 540
    static let maxHeight: CGFloat = 720
    static let leftColumn: CGFloat = 462
    static let rightColumn: CGFloat = 338
    static let columnGap: CGFloat = 16
    static let horizontalPadding: CGFloat = 20
    static let cornerRadius: CGFloat = 22
}

enum MenuPanelTab: String, CaseIterable, Hashable {
    case menuBar
    case display

    var title: String {
        switch self {
        case .menuBar: return "Menu Bar"
        case .display: return "Display"
        }
    }

    var symbol: String {
        switch self {
        case .menuBar: return "dial.low"
        case .display: return "macwindow"
        }
    }
}

/// The menu bar popover: sculptural hero clock, two-month calendar, compact widget strip,
/// equal-height tabbed inspector (`Menu Bar` | `Display`), and persistent system footer.
@MainActor
struct MenuPanelView: View {
    @ObservedObject var model: MenuPanelModel
    @State private var activeTab: MenuPanelTab

    init(model: MenuPanelModel, initialTab: MenuPanelTab = .menuBar) {
        self.model = model
        _activeTab = State(initialValue: initialTab)
    }

    private var state: MenuPanelModel.State { model.state }

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: MenuPanelLayout.columnGap) {
                leftColumn
                    .frame(width: MenuPanelLayout.leftColumn, alignment: .topLeading)
                rightColumn
                    .frame(width: MenuPanelLayout.rightColumn, alignment: .topLeading)
            }
            .fixedSize(horizontal: false, vertical: true)

            Rectangle()
                .fill(PanelPalette.hairline)
                .frame(height: 1)

            footer
        }
        .padding(.horizontal, MenuPanelLayout.horizontalPadding)
        .padding(.top, 18)
        .padding(.bottom, 15)
        .frame(width: MenuPanelLayout.size.width, alignment: .topLeading)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: MenuPanelLayout.cornerRadius, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Background

    private var background: some View {
        RoundedRectangle(cornerRadius: MenuPanelLayout.cornerRadius, style: .continuous)
            .fill(PanelPalette.background)
            .overlay(
                RoundedRectangle(cornerRadius: MenuPanelLayout.cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.14), Color.white.opacity(0.06)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
    }

    // MARK: - Left Column

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero
            calendar
            widgetCard
        }
    }

    /// The hero's two tones: the reference's own when no colour has been chosen, otherwise the
    /// chosen colour and a lighter partner.
    private static func sameColour(_ lhs: NSColor, _ rhs: NSColor) -> Bool {
        guard let left = lhs.usingColorSpace(.sRGB), let right = rhs.usingColorSpace(.sRGB) else {
            return false
        }
        return abs(left.redComponent - right.redComponent) < 0.002
            && abs(left.greenComponent - right.greenComponent) < 0.002
            && abs(left.blueComponent - right.blueComponent) < 0.002
    }

    private var heroColours: (accent: Color, alternate: Color) {
        let accent = Color(nsColor: state.accent)
        if Self.sameColour(state.accent, PanelPalette.defaultAccent) {
            return (Color(red: 252 / 255, green: 93 / 255, blue: 76 / 255),
                    Color(red: 255 / 255, green: 134 / 255, blue: 124 / 255))
        }
        return (accent, Color(nsColor: PanelPalette.paled(state.accent, by: 0.27)))
    }

    @State private var heroHovered = false

    private var hero: some View {
        ZStack(alignment: .bottomTrailing) {
            MenuHeroClock(hour: state.hourText, minute: state.minuteText,
                          meridiem: state.meridiem,
                          accent: heroColours.accent,
                          alternate: heroColours.alternate)
                .frame(width: MenuPanelLayout.leftColumn,
                       height: MenuPanelLayout.leftColumn * 214 / 600)

            if heroHovered {
                Text(state.use24Hour ? "24h" : "12h")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.70))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
                    .padding(4)
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.setMenu24(!state.use24Hour)
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                heroHovered = hovering
            }
        }
        .help("Click to toggle 12/24-hour hero clock")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Current time \(state.time)\(state.meridiem.map { " \($0)" } ?? "")")
        .accessibilityHint("Toggles 12-hour and 24-hour format")
        .accessibilityAddTraits(.isButton)
    }

    private var calendar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Calendar")
                    .sectionLabel()
                Spacer()
                Button { model.showPreviousMonths() } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(PanelIconButton())
                .help("Previous months")
                .accessibilityLabel("Previous months")

                Button("Today") { model.showThisMonth() }
                    .buttonStyle(PanelSmallButton())
                    .disabled(state.monthOffset == 0)

                Button { model.showNextMonths() } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(PanelIconButton())
                .help("Next months")
                .accessibilityLabel("Next months")
            }

            HStack(alignment: .top, spacing: 28) {
                ForEach(Array(state.months.enumerated()), id: \.offset) { _, month in
                    CalendarMonth(month: month)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(card)
    }

    private var widgetCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Widgets")
                    .sectionLabel()
                Spacer()
                Text("Mac · iPhone · CarPlay")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.62))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
            }

            Text("Right-click the desktop → **Edit Widgets…** → search **jump hour**.")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.76))
                .fixedSize(horizontal: false, vertical: true)

            Text("Dial (Minutes in Words) · Digital Time (Small & Medium) · Split Digital · Calendar Date")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.46))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(card)
    }

    // MARK: - Right Column (Tabbed Inspector)

    private var displayHasActiveFeatures: Bool {
        state.windowMargin || (state.hasBuiltinDisplay && state.roundedBottomCorners)
    }

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            tabBar

            Group {
                switch activeTab {
                case .menuBar:
                    menuBarInspector
                case .display:
                    displayInspector
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .background(card)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(MenuPanelTab.allCases, id: \.self) { tab in
                PanelTabButton(
                    title: tab.title,
                    symbol: tab.symbol,
                    selected: activeTab == tab,
                    showsActiveDot: tab == .display && displayHasActiveFeatures
                ) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        activeTab = tab
                    }
                }
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
    }

    // MARK: - Menu Bar Inspector Tab

    private var menuBarInspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            compactPreviewStrip

            Rectangle()
                .fill(PanelPalette.hairline)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 8.5) {
                settingRow("Hour") {
                    PanelSegmented(options: [("12", false), ("24", true)],
                                   selection: state.icon24,
                                   onSelect: { model.setIcon24($0) })
                }

                settingRow("Number") {
                    PanelSegmented(options: [("Standard", false), ("Rounded", true)],
                                   selection: state.rounded,
                                   onSelect: { model.setNumberRounded($0) })
                }

                settingRow("Weight") {
                    PanelSelect(options: Preferences.NumberWeight.allCases.map { ($0.title, $0) },
                                selection: state.weight,
                                onSelect: { model.setWeight($0) })
                }

                settingRow("Minute") {
                    PanelSegmented(options: [("Bar", Preferences.MinuteHand.bar),
                                             ("Dot", Preferences.MinuteHand.dot)],
                                   selection: state.minuteHand,
                                   onSelect: { model.setMinuteHand($0) })
                }

                settingRow("Style") {
                    PanelSegmented(options: MenuBarIconStyle.allCases.map { ($0.title, $0) },
                                   selection: state.iconStyle,
                                   onSelect: { model.setIconStyle($0) })
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("Colour")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                    Spacer()
                    Button("Other…") { model.chooseCustomColour() }
                        .buttonStyle(PanelMiniButton())
                }
                HStack(spacing: 0) {
                    ForEach(Array(PanelPalette.swatches.enumerated()), id: \.element.id) { index, swatch in
                        if index > 0 { Spacer(minLength: 2) }
                        SwatchButton(swatch: swatch,
                                     selected: PanelPalette.matches(state.ink, swatch.ink)) {
                            model.setInk(swatch.ink)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }

            Rectangle()
                .fill(PanelPalette.hairline)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 8.5) {
                settingRow("Filled icon") {
                    PanelSwitch(label: "Filled icon",
                                isOn: Binding(get: { state.filled }, set: { model.setFilled($0) }))
                }

                settingRow("Per-display icons") {
                    PanelSwitch(label: "Per-display icons",
                                isOn: Binding(get: { state.perDisplay }, set: { model.setPerDisplay($0) }))
                }

                if state.perDisplay && !state.displays.isEmpty {
                    let list = VStack(alignment: .leading, spacing: 6) {
                        ForEach(state.displays) { display in
                            displayRow(display)
                        }
                    }
                    .padding(.leading, 10)
                    .padding(.vertical, 1)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(PanelPalette.hairline)
                            .frame(width: 1)
                    }

                    if state.displays.count > 2 {
                        ScrollView(.vertical, showsIndicators: true) {
                            list
                        }
                        .frame(maxHeight: 62)
                    } else {
                        list
                    }
                }
            }

            if state.notificationCenterAvailable {
                Rectangle()
                    .fill(PanelPalette.hairline)
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 6) {
                    settingRow("Click opens Notification Center") {
                        PanelSwitch(label: "Click opens Notification Center",
                                    isOn: Binding(get: { state.clickOpensNotificationCenter },
                                                  set: { model.setClickOpensNotificationCenter($0) }))
                    }

                    if state.clickOpensNotificationCenter {
                        settingRow("Animation") {
                            PanelSegmented(
                                options: NotificationCenterAnimation.allCases.map { ($0.title, $0) },
                                selection: state.notificationCenterAnimation,
                                onSelect: { model.setNotificationCenterAnimation($0) }
                            )
                        }
                        .padding(.leading, 10)
                        .padding(.vertical, 1)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(PanelPalette.hairline)
                                .frame(width: 1)
                        }
                    }

                    Text("⌘-click or right-click opens jump hour.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.48))
                        .fixedSize(horizontal: false, vertical: true)

                    if state.clickOpensNotificationCenter && !state.notificationCenterTrusted {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                            Text("Accessibility access needed")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Open Settings") { model.openNotificationCenterAccessibilitySettings() }
                                .buttonStyle(PanelMiniButton())
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.orange.opacity(0.12))
                        )
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var compactPreviewStrip: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(
                        colors: state.barIsDark
                            ? [Color(red: 0.20, green: 0.19, blue: 0.28),
                               Color(red: 0.31, green: 0.23, blue: 0.24)]
                            : [Color(red: 0.90, green: 0.91, blue: 0.97),
                               Color(red: 0.98, green: 0.93, blue: 0.90)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.white.opacity(state.barIsDark ? 0.12 : 0.24), lineWidth: 1)
                    )
                if let preview = state.preview {
                    Image(nsImage: preview)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 34, height: 34)
                }
            }
            .frame(width: 52, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text("Menu Bar Icon")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Text(iconSummary)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.54))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var iconSummary: String {
        let number = state.rounded ? "Rounded" : "Standard"
        let hand = state.minuteHand == .dot ? "Dot" : "Bar"
        let ink: String
        switch state.ink {
        case .invert: ink = "Invert"
        case .colour(let colour):
            let match = PanelPalette.swatches.first { PanelPalette.matches($0.ink, .colour(colour)) }
            ink = match?.name ?? "Colour"
        }
        return "\(number) \(state.weight.title) · \(hand) · \(ink)\(state.filled ? " · Filled" : "")"
    }

    // MARK: - Display Inspector Tab

    private var displayInspector: some View {
        VStack(alignment: .leading, spacing: 11) {
            displaySchematicBanner

            Rectangle()
                .fill(PanelPalette.hairline)
                .frame(height: 1)

            // Window margin + Display frame group
            VStack(alignment: .leading, spacing: 7) {
                settingRow("Window margin") {
                    PanelSwitch(label: "Window margin",
                                isOn: Binding(get: { state.windowMargin },
                                              set: { model.setWindowMargin($0) }))
                }

                Text("Leaves 20 pt on sides and bottom; top meets the menu bar.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.48))
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 4) {
                    settingRow("Display frame") {
                        PanelSwitch(label: "Display frame",
                                    isOn: Binding(get: { state.windowMarginFrame },
                                                  set: { model.setWindowMarginFrame($0) }))
                            .disabled(!state.windowMargin)
                    }
                    Text("Continues the menu bar around margins to hide stacked shadows.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.46))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .opacity(state.windowMargin ? 1.0 : 0.42)
                .padding(.leading, 10)
                .padding(.top, 2)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(PanelPalette.hairline)
                        .frame(width: 1)
                }

                if state.windowMargin && !state.accessibilityTrusted && !state.windowMarginHelperBased {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text("Accessibility access needed")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Open Settings") { model.openWindowMarginAccessibilitySettings() }
                            .buttonStyle(PanelMiniButton())
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                    )
                } else if state.windowMargin && state.windowMarginHelperBased {
                    Text("The clock helper asks for Accessibility the first time.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.48))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Rectangle()
                .fill(PanelPalette.hairline)
                .frame(height: 1)

            // Built-in Display rounded bottom corners
            VStack(alignment: .leading, spacing: 7) {
                if state.hasBuiltinDisplay {
                    settingRow("Rounded bottom corners") {
                        HStack(spacing: 7) {
                            if state.roundedBottomCorners {
                                PanelSelect(
                                    options: [(title: "Auto", value: CGFloat?.none)]
                                        + [12, 14, 16, 18, 20, 24, 28].map { (title: "\($0) pt", value: CGFloat?.some(CGFloat($0))) },
                                    selection: state.roundedBottomCornerRadius,
                                    onSelect: { model.setRoundedBottomCornerRadius($0) }
                                )
                            }
                            PanelSwitch(label: "Rounded bottom corners",
                                        isOn: Binding(get: { state.roundedBottomCorners },
                                                      set: { model.setRoundedBottomCorners($0) }))
                        }
                    }

                    Text("Rounds the built-in display’s bottom corners to match the top bezel.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.48))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Built-in display corner rounding appears when a MacBook screen is active.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.48))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var displaySummary: String {
        var parts: [String] = []
        if state.windowMargin {
            parts.append(state.windowMarginFrame ? "20 pt Margin + Frame" : "20 pt Margin")
        }
        if state.hasBuiltinDisplay && state.roundedBottomCorners {
            let r = state.roundedBottomCornerRadius.map { "\(Int($0)) pt" } ?? "Auto"
            parts.append("Corners (\(r))")
        }
        return parts.isEmpty ? "All display overlays off" : parts.joined(separator: " · ")
    }

    private var displaySchematicBanner: some View {
        let bottomRadius: CGFloat = (state.hasBuiltinDisplay && state.roundedBottomCorners)
            ? min(12, max(6, (state.roundedBottomCornerRadius ?? 17) * 0.45))
            : 2
        let inset: CGFloat = state.windowMargin ? 6 : 0
        let frameTint = state.windowMargin && state.windowMarginFrame
            ? Color(red: 0.28, green: 0.26, blue: 0.34)
            : Color.white.opacity(0.10)

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color(red: 0.14, green: 0.15, blue: 0.21),
                                 Color(red: 0.20, green: 0.16, blue: 0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )

                // Miniature MacBook screen schematic reflecting live settings
                VStack(spacing: 0) {
                    // Menu bar strip
                    HStack {
                        Spacer()
                        Circle()
                            .fill(Color.white.opacity(0.85))
                            .frame(width: 4, height: 4)
                    }
                    .padding(.horizontal, 4)
                    .frame(height: 8)
                    .background(frameTint)

                    // Desktop + Window area
                    ZStack(alignment: .top) {
                        Rectangle()
                            .fill(state.windowMargin && state.windowMarginFrame ? frameTint : Color.black.opacity(0.35))
                        RoundedRectangle(cornerRadius: state.windowMargin ? 3 : 0, style: .continuous)
                            .fill(Color.white.opacity(0.84))
                            .padding(.horizontal, inset)
                            .padding(.bottom, inset)
                    }
                }
                .frame(width: 58, height: 40)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 5,
                        bottomLeadingRadius: bottomRadius,
                        bottomTrailingRadius: bottomRadius,
                        topTrailingRadius: 5,
                        style: .continuous
                    )
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 5,
                        bottomLeadingRadius: bottomRadius,
                        bottomTrailingRadius: bottomRadius,
                        topTrailingRadius: 5,
                        style: .continuous
                    )
                    .strokeBorder(Color.black.opacity(0.85), lineWidth: 1.5)
                )
                .animation(.easeInOut(duration: 0.18), value: state.windowMargin)
                .animation(.easeInOut(duration: 0.18), value: state.windowMarginFrame)
                .animation(.easeInOut(duration: 0.18), value: state.roundedBottomCorners)
                .animation(.easeInOut(duration: 0.18), value: state.roundedBottomCornerRadius)
            }
            .frame(width: 76, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text("Display Framing")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Text(displaySummary)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.54))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func displayRow(_ display: MenuPanelModel.DisplayRow) -> some View {
        HStack(spacing: 6) {
            Text(display.name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            PanelSelect(
                options: [(title: "Auto", value: CGFloat?.none)]
                    + [22, 24, 26, 28, 30].map { (title: "\($0) pt", value: CGFloat?.some(CGFloat($0))) },
                selection: display.side,
                onSelect: { model.setDisplaySize(key: display.id, side: $0) }
            )
            PanelTogglePill(title: "Fill", isOn: display.filled) {
                model.setDisplayFilled(key: display.id, !display.filled)
            }
            .help("Filled icon on \(display.name)")
            Button("Reset") { model.resetDisplayStyle(key: display.id) }
                .buttonStyle(PanelMiniButton())
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 16) {
            HStack(spacing: 7) {
                Text("Hide System Clock")
                PanelSwitch(label: "Hide System Clock",
                            isOn: Binding(get: { state.clockHidden },
                                          set: { model.setClockHidden($0) }))
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.white.opacity(0.68))
            .help(state.clockAvailable
                  ? "Hides the macOS menu-bar clock while jump hour runs."
                  : "Needs the separate clock helper app.")

            HStack(spacing: 7) {
                Text("Launch at Login")
                PanelSwitch(label: "Launch at Login",
                            isOn: Binding(get: { state.loginEnabled },
                                          set: { model.setLaunchAtLogin($0) }))
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.white.opacity(0.68))

            if let error = state.loginError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }

            Spacer()

            Text("Rall Digital Design")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.28))

            if state.updatesAvailable {
                Button("Check for Updates") { model.checkForUpdates() }
                    .buttonStyle(PanelSmallButton())
            }

            Button("Quit jump hour") { model.quit() }
                .buttonStyle(PanelSmallButton())
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Pieces

    private var card: some View {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
            .fill(PanelPalette.card)
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(PanelPalette.cardBorder, lineWidth: 1)
            )
    }

    private func settingRow<Content: View>(_ label: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)
            Spacer(minLength: 8)
            content()
        }
    }
}

// MARK: - Calendar Month

@MainActor
private struct CalendarMonth: View {
    let month: MonthGrid

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(month.title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.90))
                .padding(.bottom, 1)
            HStack(spacing: 0) {
                ForEach(Array(month.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol.uppercased())
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.38))
                        .frame(width: 29, height: 14)
                }
            }
            ForEach(Array(month.weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { index in
                        cell(week[index])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ cell: MonthGrid.Cell?) -> some View {
        ZStack {
            if let cell {
                if cell.isToday {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 21, height: 21)
                }
                Text("\(cell.day)")
                    .font(.system(size: 11.5, weight: cell.isToday ? .bold : .regular))
                    .foregroundStyle(cell.isToday
                                     ? Color.black
                                     : (cell.isWeekend ? Color.white.opacity(0.40) : Color.white.opacity(0.86)))
                    .monospacedDigit()
            }
        }
        .frame(width: 29, height: 22)
    }
}

// MARK: - Interactive Controls

@MainActor
private struct PanelTabButton: View {
    let title: String
    let symbol: String
    let selected: Bool
    let showsActiveDot: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                if showsActiveDot {
                    Circle()
                        .fill(Color(red: 252 / 255, green: 93 / 255, blue: 76 / 255))
                        .frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(selected ? Color.white : Color.white.opacity(isHovered ? 0.78 : 0.56))
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.white.opacity(0.14) : (isHovered ? Color.white.opacity(0.05) : Color.clear))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? Color.white.opacity(0.14) : Color.clear, lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor
private struct SwatchButton: View {
    let swatch: PanelPalette.Swatch
    let selected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(swatch.id == "invert" ? Color.white.opacity(0.88) : Color(nsColor: swatch.colour))
                .frame(width: 17, height: 17)
                .overlay(
                    Circle()
                        .strokeBorder(
                            selected ? Color.white : Color.white.opacity(isHovered ? 0.55 : 0.18),
                            lineWidth: selected ? 2 : 1
                        )
                )
                .padding(2)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(swatch.name)
        .accessibilityLabel("Minute colour \(swatch.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A real `NSMenu` pop-up list so items always render cleanly above panel bounds.
@MainActor
private struct PanelSelect<Value: Hashable>: View {
    let options: [(title: String, value: Value)]
    let selection: Value
    let onSelect: (Value) -> Void
    @State private var isHovered = false
    @State private var actions: [SelectAction] = []

    private var selectedTitle: String {
        options.first { $0.value == selection }?.title ?? ""
    }

    var body: some View {
        Button {
            present()
        } label: {
            HStack(spacing: 5) {
                Text(selectedTitle)
                    .font(.system(size: 11, weight: .medium))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(isHovered ? 0.92 : 0.78))
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.12 : 0.08))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private func present() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        for option in options {
            let action = SelectAction { onSelect(option.value) }
            let item = NSMenuItem(title: option.title,
                                  action: #selector(SelectAction.fire(_:)), keyEquivalent: "")
            item.target = action
            item.representedObject = action
            item.state = option.value == selection ? .on : .off
            menu.addItem(item)
            actions.append(action)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        actions.removeAll()
    }
}

@MainActor
private final class SelectAction: NSObject {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire(_ sender: NSMenuItem) { run() }
}

@MainActor
private struct PanelSegmented<Value: Hashable>: View {
    let options: [(title: String, value: Value)]
    let selection: Value
    let onSelect: (Value) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                SegmentedOption(
                    title: option.title,
                    selected: selection == option.value
                ) {
                    onSelect(option.value)
                }
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
    }

    private struct SegmentedOption: View {
        let title: String
        let selected: Bool
        let action: () -> Void
        @State private var isHovered = false

        var body: some View {
            Button(action: action) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selected ? Color.black : Color.white.opacity(isHovered ? 0.85 : 0.64))
                    .padding(.horizontal, 10)
                    .frame(height: 21)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(selected ? Color.white.opacity(0.90) : (isHovered ? Color.white.opacity(0.06) : Color.clear))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

@MainActor
private struct PanelSwitch: View {
    var label: String = ""
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.14)) {
                isOn.toggle()
            }
        } label: {
            Capsule()
                .fill(isOn ? Color(nsColor: .controlAccentColor) : Color.white.opacity(0.18))
                .frame(width: 30, height: 17)
                .overlay {
                    Circle()
                        .fill(.white)
                        .frame(width: 13, height: 13)
                        .offset(x: isOn ? 6.5 : -6.5)
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct PanelSmallButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverButtonBody(configuration: configuration, horizontalPadding: 10, verticalPadding: 4.5, fontSize: 11.5)
    }
}

private struct PanelMiniButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverButtonBody(configuration: configuration, horizontalPadding: 8, verticalPadding: 3, fontSize: 10.5)
    }
}

private struct HoverButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let fontSize: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let hovered = isHovered && isEnabled
        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(
                !isEnabled
                    ? Color.white.opacity(0.30)
                    : (configuration.isPressed ? Color.white.opacity(0.6) : Color.white.opacity(hovered ? 0.96 : 0.84))
            )
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(!isEnabled ? 0.04 : (configuration.isPressed ? 0.14 : (hovered ? 0.12 : 0.075))))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(!isEnabled ? 0.05 : (hovered ? 0.14 : 0.08)), lineWidth: 1)
            )
            .onHover { isHovered = $0 }
    }
}

@MainActor
private struct PanelTogglePill: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isOn ? Color.black : Color.white.opacity(isHovered ? 0.88 : 0.62))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isOn ? Color.white.opacity(0.90) : Color.white.opacity(isHovered ? 0.12 : 0.075))
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct PanelIconButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IconHoverBody(configuration: configuration)
    }

    private struct IconHoverBody: View {
        let configuration: ButtonStyle.Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(isHovered ? 0.94 : 0.74))
                .frame(width: 22, height: 21)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(configuration.isPressed ? 0.15 : (isHovered ? 0.12 : 0.065)))
                )
                .onHover { isHovered = $0 }
        }
    }
}

private extension Text {
    func sectionLabel() -> some View {
        self.font(.system(size: 10.5, weight: .semibold))
            .tracking(0.85)
            .foregroundStyle(.white.opacity(0.42))
            .textCase(.uppercase)
    }
}
