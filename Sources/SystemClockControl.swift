import AppKit

/// Hides Apple's menu-bar clock.
///
/// The mechanism is a private framework, so the App Store build cannot carry it: that build talks
/// to the separately distributed clock helper over distributed notifications. The Developer ID
/// build calls the framework directly, as it always has.
enum SystemClockControl {
    #if MAS_HELPER
    static var isAvailable: Bool { helperInstalled }

    static var isClockHidden: Bool { UserDefaults.standard.bool(forKey: "requestedClockHidden") }

    static func setClockHidden(_ hidden: Bool) {
        UserDefaults.standard.set(hidden, forKey: "requestedClockHidden")
        // A URL is the sandbox-legal way to reach the helper: it launches it if needed and
        // carries the state in the query.
        guard let url = URL(string: "jumphour-clock://set?hidden=\(hidden ? 1 : 0)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Whether the helper is installed. Without it the menu item tells the user what to install.
    static var helperInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: ClockHelperNotification.bundleID) != nil
    }
    #else
    private static let restriction = MenuBarRestriction()

    static var isAvailable: Bool { restriction.isAvailable }
    static var isClockHidden: Bool { restriction.isClockHidden }
    static func setClockHidden(_ hidden: Bool) { restriction.setClockHidden(hidden) }
    #endif
}
