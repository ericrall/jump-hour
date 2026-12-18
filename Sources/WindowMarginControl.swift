import AppKit

/// The window-margin guard's public face. The Developer ID build runs the guard in-process; the
/// App Store build cannot control other apps from its sandbox, so it drives the separately
/// distributed clock helper over the `jumphour-window` URL scheme.
enum WindowMarginControl {
    /// Whether this build can perform the action at all. The App Store build needs a helper that
    /// understands the window-margin scheme; the direct build always can.
    static var isAvailable: Bool {
        #if MAS_HELPER
        helperHandlesWindowMargins
        #else
        true
        #endif
    }

    /// Whether the guard is running in a separate helper. The panel uses this to explain where
    /// the Accessibility prompt comes from.
    static var isHelperBased: Bool {
        #if MAS_HELPER
        true
        #else
        false
        #endif
    }

    /// Whether the process that actually moves windows has Accessibility access. In the App
    /// Store build that process is the helper, whose privacy state the sandboxed app cannot read;
    /// report trusted so the panel does not show a permanent warning.
    static var isTrusted: Bool {
        #if MAS_HELPER
        true
        #else
        WindowMarginGuard.isTrusted
        #endif
    }

    static var helperInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: ClockHelperNotification.bundleID) != nil
    }

    /// Whether the installed helper advertises the window-margin URL scheme. An old helper
    /// answers nil, which is how the app offers the update instead of silently doing nothing.
    static var helperHandlesWindowMargins: Bool {
        #if MAS_HELPER
        guard let url = URL(string: "\(ClockHelperNotification.windowScheme)://set") else { return false }
        return NSWorkspace.shared.urlForApplication(toOpen: url) != nil
        #else
        true
        #endif
    }

    /// Turn the guard on or off. In the direct build this starts/stops the in-process guard; in
    /// the App Store build it asks the helper to do so.
    static func setEnabled(_ enabled: Bool) {
        #if MAS_HELPER
        // A user toggle may show the helper's Accessibility prompt; a launch restore must not.
        openHelper(enabled: enabled, prompt: enabled)
        #else
        if enabled {
            WindowMarginGuard.shared.start()
        } else {
            WindowMarginGuard.shared.stop()
        }
        #endif
    }

    /// Called at launch and quit. The App Store build tells the helper even when the setting is
    /// off, because the helper persists its own state across relaunches.
    static func apply(_ enabled: Bool) {
        #if MAS_HELPER
        openHelper(enabled: enabled, prompt: false)
        #else
        setEnabled(enabled)
        #endif
    }

    /// Ask the process that owns Accessibility permission to register itself. In the App Store
    /// build the helper shows this prompt when it receives the URL.
    @discardableResult
    static func requestAccessibility() -> Bool {
        #if MAS_HELPER
        true
        #else
        WindowMarginGuard.requestAccessibility()
        #endif
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    #if MAS_HELPER
    private static func openHelper(enabled: Bool, prompt: Bool) {
        let value = enabled ? 1 : 0
        let ask = prompt ? 1 : 0
        guard let url = URL(string:
            "\(ClockHelperNotification.windowScheme)://set?enabled=\(value)&prompt=\(ask)") else { return }
        NSWorkspace.shared.open(url)
    }
    #endif
}
