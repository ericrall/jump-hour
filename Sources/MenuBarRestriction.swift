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
    private var activeAllowedBundles: Set<String> = []
    private var installedBundleIDs: Set<String> = []
    private var lastDiskScanTime: TimeInterval = 0
    private var diskScanInFlight = false
    private let scanQueue = DispatchQueue(label: "com.theralls.hourring.menubarscan", qos: .utility)
    private static let diskScanInterval: TimeInterval = 300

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
        let bundleSet = currentAllowedBundleSet()
        let bundles = bundleSet.sorted()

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
                self.activeAllowedBundles = bundleSet
                self.observeWorkspace()
                self.startRefreshTimer()
                self.refreshInstalledBundleIDsInBackgroundIfNeeded()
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
        activeAllowedBundles.removeAll()
    }

    // MARK: - Allow-list

    /// Every app whose menu-bar item should survive. System items are handled by the
    /// integer allow-list; these ids cover third-party items. Disk scanning runs on a
    /// background utility queue and is cached so launches never block the main thread.
    private func currentAllowedBundleSet() -> Set<String> {
        var identifiers = Self.runningBundleIDs()
        identifiers.formUnion(installedBundleIDs)
        identifiers.insert(Bundle.main.bundleIdentifier ?? "com.theralls.hourring")
        identifiers.insert("com.apple.controlcenter")
        identifiers.insert("com.apple.systemuiserver")
        identifiers.insert("com.apple.notificationcenterui")
        return identifiers
    }

    private func refreshInstalledBundleIDsInBackgroundIfNeeded() {
        let now = ProcessInfo.processInfo.systemUptime
        guard !diskScanInFlight,
              installedBundleIDs.isEmpty || (now - lastDiskScanTime) >= Self.diskScanInterval else {
            return
        }
        diskScanInFlight = true
        scanQueue.async { [weak self] in
            var discovered = Set<String>()
            for base in ["/Applications", NSString(string: "~/Applications").expandingTildeInPath,
                         "/System/Applications"] {
                for url in Self.appBundles(in: base, depth: 2) {
                    if let id = Bundle(url: url)?.bundleIdentifier {
                        discovered.insert(id)
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.diskScanInFlight = false
                self.lastDiskScanTime = ProcessInfo.processInfo.systemUptime
                let addedNew = !discovered.isSubset(of: self.activeAllowedBundles)
                self.installedBundleIDs = discovered
                if self.assertion != nil && addedNew {
                    self.reapply()
                }
            }
        }
    }

    private static func appBundles(in path: String, depth: Int) -> [URL] {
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
        let token = center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                       object: nil, queue: .main) { [weak self] note in
            guard let self, self.assertion != nil else { return }
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               let id = app.bundleIdentifier,
               self.activeAllowedBundles.contains(id) {
                return
            }
            self.reapply()
        }
        workspaceObservers.append(token)
    }

    private func removeWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach(center.removeObserver)
        workspaceObservers.removeAll()
    }

    /// The allow-list is a snapshot, so a menu-bar app that starts later would be
    /// hidden. React to untracked launches, and poll cheaply in case a notification is
    /// missed (a launch that happened while this app was asleep, for instance).
    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self, self.assertion != nil else { return }
            let running = Self.runningBundleIDs()
            guard !running.isSubset(of: self.activeAllowedBundles) else { return }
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
