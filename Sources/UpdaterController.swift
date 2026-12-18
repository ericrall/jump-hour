import AppKit

#if !MAS_HELPER && canImport(Sparkle)
import Sparkle

/// Owns Sparkle 2 auto-updates for the direct Developer ID build of jump hour.
///
/// Updates are EdDSA-verified against `SUPublicEDKey` from the feed at
/// `https://rall.digital/downloads/jump-hour-appcast.xml`. Automatic checks and
/// silent background installs run via `Info-direct.plist`, and
/// `willInstallUpdateOnQuit` installs downloaded updates immediately instead of
/// waiting for a menu-bar app that rarely quits.
///
/// Excluded completely from the Mac App Store (`MAS_HELPER`) and iOS targets.
final class UpdaterController: NSObject, SPUUpdaterDelegate {
    static let shared = UpdaterController()

    private var controller: SPUStandardUpdaterController?

    var isAvailable: Bool { true }

    private override init() {
        super.init()
    }

    func start() {
        guard controller == nil else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
    }

    func checkForUpdates() {
        start()
        NSApp.activate(ignoringOtherApps: true)
        controller?.updater.checkForUpdates()
    }

    // MARK: - SPUUpdaterDelegate

    func updater(_ updater: SPUUpdater,
                 willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        immediateInstallHandler()
        return true
    }
}
#else
/// No-op stub for Mac App Store builds and standalone test harnesses.
final class UpdaterController {
    static let shared = UpdaterController()

    var isAvailable: Bool { false }

    private init() {}

    func start() {}
    func checkForUpdates() {}
}
#endif
