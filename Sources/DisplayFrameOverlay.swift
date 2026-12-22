import AppKit
import SwiftUI

/// Draws the display frame around `geometry.cutoutRect` using an even-odd continuous-corner mask,
/// seamlessly continuing the menu bar down the left, right, and bottom margins to mask stacked
/// window drop shadows.
final class DisplayFrameView: NSView {
    private var geometry: DisplayFrameGeometry?
    private var fill: DisplayFrameBackdrop.Fill?
    private var borderColor: NSColor?

    override var isOpaque: Bool { false }

    func configure(geometry: DisplayFrameGeometry,
                   fill: DisplayFrameBackdrop.Fill,
                   borderColor: NSColor) {
        self.geometry = geometry
        self.fill = fill
        self.borderColor = borderColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        guard let geometry, let fill else { return }

        // Continuous squircle aperture matching macOS 27's 16 pt NSThemeFrame corners.
        let cutoutPath = Path(roundedRect: geometry.cutoutRect,
                              cornerRadius: geometry.cornerRadius,
                              style: .continuous).cgPath

        let framePath = CGMutablePath()
        framePath.addRect(bounds)
        framePath.addPath(cutoutPath)

        ctx.saveGState()
        ctx.addPath(framePath)
        ctx.clip(using: .evenOdd)

        switch fill {
        case .solid(let color):
            ctx.setFillColor(color.cgColor)
            ctx.fill(bounds)

        case .gradient(let top, let bottom):
            if let space = CGColorSpace(name: CGColorSpace.sRGB),
               let gradient = CGGradient(
                   colorsSpace: space,
                   colors: [top.cgColor, bottom.cgColor] as CFArray,
                   locations: [0, 1]
               ) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: bounds.midX, y: bounds.maxY),
                    end: CGPoint(x: bounds.midX, y: bounds.minY),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            } else {
                ctx.setFillColor(top.cgColor)
                ctx.fill(bounds)
            }

        case .image(let cgImage):
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: bounds)
        }

        // Crisp 1-device-pixel rim strictly on the frame side of the cutout, matching macOS's
        // top window hairline under the menu bar. Because `framePath` has zero thickness along
        // the open top segment under the menu bar, that straight top edge is not double-stroked.
        if let borderColor {
            let scale = max(1, window?.backingScaleFactor ?? 2)
            ctx.addPath(cutoutPath)
            ctx.setStrokeColor(borderColor.cgColor)
            ctx.setLineWidth(2.0 / scale)
            ctx.strokePath()
        }

        ctx.restoreGState()
    }
}

/// Click-through, shadowless borderless window positioned just above normal app windows
/// (`normal + 1`) so it masks all level-0 drop shadows while remaining below floating panels,
/// the Dock, the menu bar, and context menus.
final class DisplayFrameWindow: NSWindow {
    let frameView = DisplayFrameView(frame: .zero)

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        isMovable = false
        canHide = false
        hidesOnDeactivate = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)
        // Explicitly opt out of Full-Screen Spaces and Split View tiling so macOS never tiles
        // the frame alongside full-screen apps or shows it in Mission Control.
        collectionBehavior = [
            .canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone, .fullScreenDisallowsTiling,
        ]
        contentView = frameView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Manages one `DisplayFrameWindow` per active display whenever the Window Margin guard and its
/// Display Frame option are enabled.
@MainActor
final class DisplayFrameOverlayController {
    private var windows: [String: DisplayFrameWindow] = [:]
    private var enabled = false
    private var suspended = false
    private var focusedScreen: NSScreen?
    private var focusedBarIsDark: Bool?

    private var observers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var storeWatcher: DispatchSourceFileSystemObject?
    private var storeFD: CInt = -1
    private var pendingReload: DispatchWorkItem?
    private var visibilityTimer: Timer?

    /// Updates whether the frame overlay should be active, plus the latest focused menu-bar state.
    func setEnabled(_ enabled: Bool,
                    focusedScreen: NSScreen? = nil,
                    focusedBarIsDark: Bool? = nil) {
        if let focusedScreen { self.focusedScreen = focusedScreen }
        if let focusedBarIsDark { self.focusedBarIsDark = focusedBarIsDark }

        let changed = self.enabled != enabled
        self.enabled = enabled

        if enabled {
            if changed {
                installObservers()
                startWallpaperStoreWatcher()
                startVisibilityTimer()
            }
            rebuildAll()
        } else {
            tearDown()
        }
    }

    /// Updates menu-bar appearance info (e.g. when the focused bar flips light/dark or screens
    /// change) and refreshes the frame surfaces if currently enabled.
    func updateAppearance(focusedScreen: NSScreen?, focusedBarIsDark: Bool) {
        self.focusedScreen = focusedScreen
        self.focusedBarIsDark = focusedBarIsDark
        guard enabled, !suspended else { return }
        rebuildAll()
    }

    /// Temporarily hides all frame windows while the session is locked or displays are asleep.
    func setSuspended(_ suspended: Bool) {
        self.suspended = suspended
        if suspended {
            for window in windows.values { window.orderOut(nil) }
        } else if enabled {
            rebuildAll()
        }
    }

    /// Tears down all windows, observers, timers, and file watchers.
    func tearDown() {
        enabled = false
        pendingReload?.cancel()
        pendingReload = nil
        stopVisibilityTimer()
        stopWallpaperStoreWatcher()
        removeObservers()
        for window in windows.values { window.orderOut(nil) }
        windows.removeAll()
    }

    // MARK: - Rendering & visibility

    func rebuildAll() {
        guard enabled, !suspended else {
            for window in windows.values { window.orderOut(nil) }
            return
        }

        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            for window in windows.values { window.orderOut(nil) }
            windows.removeAll()
            return
        }

        let hiddenKeys = fullscreenDisplayKeys(for: screens)
        let appIsDark = MinuteMark.isDark(NSApp.effectiveAppearance)
        var seen = Set<String>()

        for screen in screens {
            let key = MenuBarOverlayController.displayKey(for: screen)
            let policy = FullscreenDisplayDetector.marginPolicy(for: screen)
            guard policy.isEnabled,
                  let geometry = DisplayFrameGeometry(screenFrame: screen.frame,
                                                      visibleFrame: screen.visibleFrame,
                                                      policy: policy) else {
                windows[key]?.orderOut(nil)
                windows[key] = nil
                continue
            }
            seen.insert(key)

            let window = windows[key] ?? {
                let created = DisplayFrameWindow()
                windows[key] = created
                return created
            }()

            let barIsDark: Bool
            if let focusedScreen, screen == focusedScreen, let focusedBarIsDark {
                barIsDark = focusedBarIsDark
            } else {
                barIsDark = appIsDark
            }

            let fill = DisplayFrameBackdrop.resolve(
                for: screen,
                displayKey: key,
                geometry: geometry,
                barIsDark: barIsDark
            )
            let borderColor = DisplayFrameBackdrop.innerBorderColor(barIsDark: barIsDark)

            if window.frame != geometry.windowFrame {
                window.setFrame(geometry.windowFrame, display: false)
            }
            window.frameView.frame = NSRect(origin: .zero, size: geometry.windowFrame.size)
            window.frameView.configure(geometry: geometry, fill: fill, borderColor: borderColor)

            if hiddenKeys.contains(key) {
                if window.isVisible { window.orderOut(nil) }
            } else if !window.isVisible {
                window.orderFrontRegardless()
            }
        }

        for (key, window) in windows where !seen.contains(key) {
            window.orderOut(nil)
            windows[key] = nil
        }
    }

    /// Immediately hides or restores display frames using a freshly computed set of fullscreen
    /// display keys (pushed from `WindowMarginGuard` on its 75 ms tick).
    func applyFullscreenDisplayKeys(_ hiddenKeys: Set<String>) {
        guard enabled, !suspended else { return }
        for (key, window) in windows {
            if hiddenKeys.contains(key) {
                if window.isVisible { window.orderOut(nil) }
            } else if !window.isVisible {
                window.orderFrontRegardless()
            }
        }
    }

    /// Lightweight periodic pass that hides/restores individual displays as fullscreen apps or
    /// borderless fullscreen videos enter and leave without re-reading the wallpaper.
    func syncFullscreenVisibility() {
        guard enabled, !suspended else { return }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        applyFullscreenDisplayKeys(fullscreenDisplayKeys(for: screens))
    }

    /// Displays currently occupied by a fullscreen Space, Split View, or fullscreen video/app.
    /// Uses pure CGWindowList signals (no AX IPC on the main thread).
    private func fullscreenDisplayKeys(for screens: [NSScreen]) -> Set<String> {
        FullscreenDisplayDetector.liveFullscreenDisplayKeys(for: screens, allowAXProbe: false)
    }

    // MARK: - Observers & wallpaper store watcher

    private func scheduleReload(delay: TimeInterval = 0.15) {
        pendingReload?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.rebuildAll()
        }
        pendingReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()

        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                DesktopWallpaperRegistry.shared.reset()
                self?.rebuildAll()
            }
        })

        observers.append(workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.syncFullscreenVisibility()
                self?.scheduleReload(delay: 0.08)
            }
        })

        observers.append(workspace.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.syncFullscreenVisibility() }
        })

        observers.append(workspace.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.rebuildAll() }
        })

        observers.append(workspace.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.scheduleReload(delay: 0.25) }
        })

        distributedObservers.append(distributed.addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.scheduleReload(delay: 0.15) }
        })

        distributedObservers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.desktop.changed"),
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.scheduleReload(delay: 0.20) }
        })
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        for obs in observers {
            center.removeObserver(obs)
            workspace.removeObserver(obs)
        }
        for obs in distributedObservers {
            distributed.removeObserver(obs)
        }
        observers.removeAll()
        distributedObservers.removeAll()
    }

    /// Watches `~/Library/Application Support/com.apple.wallpaper/Store/` so wallpaper edits
    /// (which macOS writes atomically into `Index.plist`) refresh the display frame immediately.
    private func startWallpaperStoreWatcher() {
        stopWallpaperStoreWatcher()
        let path = DisplayFrameBackdrop.wallpaperStoreDirectoryURL.path
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        storeFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend, .attrib],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in self?.scheduleReload(delay: 0.20) }
        }
        source.setCancelHandler {
            close(fd)
        }
        storeWatcher = source
        source.resume()
    }

    private func stopWallpaperStoreWatcher() {
        if let watcher = storeWatcher {
            watcher.cancel()
            storeWatcher = nil
            storeFD = -1
        } else if storeFD >= 0 {
            close(storeFD)
            storeFD = -1
        }
    }

    private func startVisibilityTimer() {
        stopVisibilityTimer()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncFullscreenVisibility() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        visibilityTimer = timer
    }

    private func stopVisibilityTimer() {
        visibilityTimer?.invalidate()
        visibilityTimer = nil
    }
}
