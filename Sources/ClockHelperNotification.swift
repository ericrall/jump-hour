import Foundation

/// The contract between the app and the separately distributed clock helper.
enum ClockHelperNotification {
    static let set = "com.theralls.hourring.clockhelper.set"
    static let bundleID = "com.theralls.hourring.clockhelper"
    /// The helper's second URL scheme. The old helper only declares `jumphour-clock`, so an App
    /// Store build can tell an installed helper that predates the window-margin feature.
    static let windowScheme = "jumphour-window"
}
