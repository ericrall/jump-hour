import AppKit
import WidgetKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let prefs = Preferences()
    private var status: StatusItemController!

    func applicationDidBecomeActive(_ notification: Notification) {
        // A widget host that failed a reload schedules the next attempt a day out. Ask again
        // whenever the app is in front, so the widget recovers on its own.
        WidgetCenter.shared.reloadAllTimelines()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if isSecondInstance {
            NSApp.terminate(nil)
            return
        }

        prefs.materializeDefaults()
        status = StatusItemController(prefs: prefs)
        UpdaterController.shared.start()
        // A desktop widget can sit on an old timeline after an update; nudge WidgetKit.
        WidgetCenter.shared.reloadAllTimelines()
        // Always tell the mechanism, not just when hiding: the helper persists its own state, and
        // it must be told to restore when the preference is off.
        SystemClockControl.setClockHidden(prefs.hideSystemClock)
        // The guard is opt-in; it starts here so a login-item launch keeps the last choice.
        WindowMarginControl.apply(prefs.windowMarginGuard)
    }

    func applicationWillTerminate(_ notification: Notification) {
        status?.tearDownOverlays()
        SystemClockControl.setClockHidden(false)
        WindowMarginControl.apply(false)
    }

    /// LaunchServices normally prevents a second copy, but the binary can also be
    /// run straight out of the build directory. One icon per app.
    ///
    /// The list is not proof of life: a LaunchServices record can outlive its process
    /// (a killed build-directory copy did exactly that and made every new launch quit
    /// itself — including the one a widget click asked for). Only a real PID counts.
    private var isSecondInstance: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let mine = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { app in
                guard app.processIdentifier != mine, !app.isTerminated else { return false }
                return kill(app.processIdentifier, 0) == 0
            }
    }
}
