#if !MAS_HELPER
import AppKit
import ObjectiveC

/// Hides Apple's menu-bar clock by holding a MenuBarClientCore "assessment mode"
/// visibility restriction — the mechanism behind Bartender 7's advanced
/// "allow hiding system items" flag.
///
/// Private and unsupported: the framework is not public API, the clock's system item
/// id (2) was found by bisecting the allow-list on macOS 27.3, and the restriction
/// hides anything not on the allow-list — including iPhone Live Activities, whose
/// owning bundle cannot be enumerated locally. While active, the clock is gone and
/// clicking that spot no longer opens Notification Center.
final class MenuBarRestriction {
    static let clockSystemItemID = 2
    private static let systemItemIDs = 0..<256
    private static let frameworkPath =
        "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"

    private var assertion: NSObject?
    private var assertionClass: NSObject.Type?
    private var configurationClass: NSObject.Type?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var refreshTimer: Timer?
    private var lastRunningBundleIDs: Set<String> = []

    var isClockHidden: Bool { assertion != nil }

    /// Whether this macOS has the framework and the selectors we depend on.
    var isAvailable: Bool {
        guard load() else { return false }
        return true
    }

    private func load() -> Bool {
        if configurationClass != nil, assertionClass != nil { return true }
        guard dlopen(Self.frameworkPath, RTLD_NOW | RTLD_LOCAL) != nil,
              let config = NSClassFromString("MBAssessmentModeConfiguration") as? NSObject.Type,
              let assertion = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type else {
            return false
        }
        let initSelector = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
        let activateSelector = NSSelectorFromString("activateWithConfiguration:completionHandler:")
        let invalidateSelector = NSSelectorFromString("invalidate")
        guard config.instancesRespond(to: initSelector),
              assertion.instancesRespond(to: activateSelector),
              assertion.instancesRespond(to: invalidateSelector) else {
            return false
        }
        configurationClass = config
        assertionClass = assertion
        return true
    }

    // MARK: - Toggle

    func setClockHidden(_ hidden: Bool) {
        if hidden { activate() } else { deactivate() }
    }

    private func activate() {
        guard load(), assertion == nil, let configurationClass, let assertionClass else { return }

        let allowedItems = Self.systemItemIDs.filter { $0 != Self.clockSystemItemID }
        let bundles = allowedBundleIdentifiers()

        guard let allocated = configurationClass.perform(NSSelectorFromString("alloc"))?
                .takeUnretainedValue() as? NSObject,
              let configuration = allocated
                .perform(NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:"),
                         with: allowedItems as NSArray, with: bundles as NSArray)?
                .takeUnretainedValue() as? NSObject,
              let newAssertion = assertionClass.perform(NSSelectorFromString("alloc"))?
                .takeUnretainedValue() as? NSObject,
              newAssertion.perform(NSSelectorFromString("init")) != nil else {
            return
        }

        typealias Completion = @convention(block) (NSError?) -> Void
        let completion: Completion = { [weak self] error in
            guard let self else { return }
            if let error {
                NSLog("chapter: clock restriction failed: %@", error.localizedDescription)
                self.assertion = nil
            } else {
                self.assertion = newAssertion
                self.lastRunningBundleIDs = Self.runningBundleIDs()
                self.observeWorkspace()
                self.startRefreshTimer()
            }
        }
        let block = unsafeBitCast(completion, to: AnyObject.self)
        newAssertion.perform(NSSelectorFromString("activateWithConfiguration:completionHandler:"),
                             with: configuration, with: block)
    }

    private func deactivate() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        removeWorkspaceObservers()
        if let assertion, assertion.responds(to: NSSelectorFromString("invalidate")) {
            assertion.perform(NSSelectorFromString("invalidate"))
        }
        assertion = nil
    }

    // MARK: - Allow-list

    /// Every app whose menu-bar item should survive. System items are handled by the
    /// integer allow-list; these ids cover third-party items. The list is a snapshot,
    /// so it is rebuilt whenever an app launches or quits.
    private func allowedBundleIdentifiers() -> [String] {
        var identifiers = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        identifiers.insert(Bundle.main.bundleIdentifier ?? "com.theralls.hourring")
        identifiers.insert("com.apple.controlcenter")
        identifiers.insert("com.apple.systemuiserver")
        identifiers.insert("com.apple.notificationcenterui")
        for base in ["/Applications", NSString(string: "~/Applications").expandingTildeInPath,
                     "/System/Applications"] {
            for url in appBundles(in: base, depth: 2) {
                if let id = Bundle(url: url)?.bundleIdentifier { identifiers.insert(id) }
            }
        }
        return identifiers.sorted()
    }

    private func appBundles(in path: String, depth: Int) -> [URL] {
        guard depth > 0 else { return [] }
        let url = URL(fileURLWithPath: path)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        var bundles: [URL] = []
        for child in contents where child.pathExtension == "app" { bundles.append(child) }
        for child in contents where child.pathExtension != "app" {
            bundles.append(contentsOf: appBundles(in: child.path, depth: depth - 1))
        }
        return bundles
    }

    // MARK: - Keeping the allow-list current

    private func observeWorkspace() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.reapply()
            }
            workspaceObservers.append(token)
        }
    }

    private func removeWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach(center.removeObserver)
        workspaceObservers.removeAll()
    }

    /// The allow-list is a snapshot, so a menu-bar app that starts later would be
    /// hidden. React to launches and quits, and poll cheaply in case a notification is
    /// missed (a launch that happened while this app was asleep, for instance).
    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self, self.assertion != nil else { return }
            guard Self.runningBundleIDs() != self.lastRunningBundleIDs else { return }
            self.reapply()
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private static func runningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    /// Re-assert with a fresh list so apps opened while the clock is hidden keep their items.
    private func reapply() {
        guard assertion != nil else { return }
        deactivate()
        activate()
    }
}
#endif
