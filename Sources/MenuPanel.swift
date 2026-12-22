import AppKit
import SwiftUI

/// The panel itself: borderless, transparent, dark, and able to become key while the app stays
/// an accessory. It draws its own rounded background.
final class MenuPanel: NSPanel {
    /// Called whenever the panel leaves the screen — by our own order or by the system.
    var onOrderOut: (() -> Void)?

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        onOrderOut?()
    }

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: MenuPanelLayout.size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .fullScreenDisallowsTiling]
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Presents the menu panel under the status item and takes it away again: the click paths,
/// the keyboard, the screen and session changes, and the once-a-second clock.
@MainActor
final class MenuPanelHost {
    private let panel = MenuPanel()
    private let hosting: NSHostingView<MenuPanelView>
    private let model: MenuPanelModel
    private var contentSize = MenuPanelLayout.size
    private var outsideMonitor: Any?
    private var localMonitor: Any?
    private var keyMonitor: Any?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var activated = false
    private var itemScreenFrame: CGRect = .zero
    private var lastHiddenAt: Date?

    init(prefs: Preferences, onChange: @escaping () -> Void) {
        model = MenuPanelModel(prefs: prefs, onChange: onChange)
        hosting = NSHostingView(rootView: MenuPanelView(model: model))
        hosting.frame = NSRect(origin: .zero, size: contentSize)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.cornerRadius = MenuPanelLayout.cornerRadius
        hosting.layer?.cornerCurve = .continuous
        hosting.layer?.masksToBounds = true
        panel.initialFirstResponder = nil
        panel.contentView = hosting
        model.onChange = { [weak self] in
            onChange()
            // The SwiftUI tree updates on the next run-loop turn; measuring now would still see
            // the old content height.
            DispatchQueue.main.async { self?.measureAndResize() }
        }
        model.onWillOpenColourPanel = { [weak self] in self?.hide(hideApp: false) }
        panel.onOrderOut = { [weak self] in self?.panelDidHide() }
        observe()
    }

    /// The panel's height follows its content while never exceeding the active display's visible
    /// frame (leaving clean breathing room below the menu bar and above the bottom edge).
    private func measureAndResize(for screen: NSScreen? = nil) {
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let activeScreen = screen ?? currentButton?.window?.screen ?? NSScreen.main
        let screenBudget = activeScreen.map {
            $0.visibleFrame.height - PanelPlacement.gap - PanelPlacement.margin * 2
        } ?? MenuPanelLayout.maxHeight
        let upperBound = min(MenuPanelLayout.maxHeight, max(320, screenBudget))
        let lowerBound = min(MenuPanelLayout.minimumHeight, upperBound)
        let height = min(max(lowerBound, fitting.height), upperBound)
        let widthBudget = activeScreen.map {
            $0.visibleFrame.width - PanelPlacement.margin * 2
        } ?? MenuPanelLayout.size.width
        let width = min(MenuPanelLayout.size.width, max(320, widthBudget))
        let size = CGSize(width: width, height: height)
        guard size != contentSize else { return }
        contentSize = size
        hosting.frame = NSRect(origin: .zero, size: size)
        if panel.isVisible, let button = currentButton {
            position(relativeTo: button)
        }
    }

    private var currentButton: NSStatusBarButton?
    private var hideAppRequested = true
    /// Called whenever the panel becomes visible or hides so off-main-thread click taps stay in sync.
    var onVisibilityChange: ((Bool) -> Void)?

    var isVisible: Bool { panel.isVisible }

    /// The status item's click: show it, or put it away.
    func toggle(relativeTo button: NSStatusBarButton) {
        if panel.isVisible {
            hide()
            return
        }
        // A click on the menu bar dismisses the panel before this handler runs; that click is
        // a "close", not an "open again".
        if let lastHiddenAt, Date().timeIntervalSince(lastHiddenAt) < 0.35 { return }
        show(relativeTo: button)
    }

    func show(relativeTo button: NSStatusBarButton) {
        guard let window = button.window, let screen = window.screen else { return }
        currentButton = button
        model.barIsDark = MinuteMark.isDark(button.effectiveAppearance)
        model.refresh()
        measureAndResize(for: screen)
        let itemFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
        itemScreenFrame = itemFrame
        let frame = PanelPlacement.frame(itemFrame: itemFrame,
                                         screenFrame: screen.frame,
                                         visibleFrame: screen.visibleFrame,
                                         size: contentSize)
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        NSApp.activate(ignoringOtherApps: true)
        activated = true
        onVisibilityChange?(true)
        panel.makeKeyAndOrderFront(nil)
        // Never highlight a control with an unsolicited keyboard focus ring when opened by mouse.
        panel.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self] in
            self?.panel.makeFirstResponder(nil)
            self?.panel.invalidateShadow()
        }
        installMonitors()
        startClock()
    }

    /// Re-place the panel against the item, keeping its measured size.
    private func position(relativeTo button: NSStatusBarButton) {
        guard let window = button.window, let screen = window.screen else { return }
        let itemFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
        itemScreenFrame = itemFrame
        let frame = PanelPlacement.frame(itemFrame: itemFrame,
                                         screenFrame: screen.frame,
                                         visibleFrame: screen.visibleFrame,
                                         size: contentSize)
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    func hide(hideApp: Bool = true) {
        guard panel.isVisible else { return }
        hideAppRequested = hideApp
        panel.orderOut(nil)
    }

    /// The panel went away: by our order, by a menu-bar click or by the system. Clean up here so
    /// every path is covered.
    private func panelDidHide() {
        removeMonitors()
        stopClock()
        lastHiddenAt = Date()
        if activated && hideAppRequested {
            // Give the front app its focus back; an accessory app has nothing else to show.
            NSApp.hide(nil)
        }
        activated = false
        hideAppRequested = false
        onVisibilityChange?(false)
    }

    // MARK: - Clock

    private func startClock() {
        stopClock()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.model.refresh() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopClock() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Dismissal

    private func installMonitors() {
        removeMonitors()
        // Clicks in other apps never reach a local monitor; clicks in ours never reach a global
        // one, so both are needed for "click anywhere else to close".
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hide()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.window !== self.panel {
                self.outsideClick(event)
            }
            return event
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            // While a modal alert is up it owns the keyboard: escape must
            // cancel the alert, not close the panel behind it.
            if NSApp.modalWindow != nil { return event }
            guard event.keyCode == 53 else { return event }   // escape
            self.hide()
            return nil
        }
    }

    private func outsideClick(_ event: NSEvent) {
        // A modal owns the interaction; a click in the alert is not a click outside the panel.
        guard NSApp.modalWindow == nil else { return }
        // A click on the status item is left to the icon's own handler, which toggles the panel;
        // hiding here as well would close and immediately reopen it in the same gesture.
        let point = event.window?.convertPoint(toScreen: event.locationInWindow)
        if let point, itemScreenFrame.contains(point) { return }
        hide()
    }

    private func removeMonitors() {
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        outsideMonitor = nil
        localMonitor = nil
        keyMonitor = nil
    }

    private func observe() {
        let workspace = NSWorkspace.shared.notificationCenter
        let center = NotificationCenter.default
        observers.append(workspace.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.hide(hideApp: false) }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.hide(hideApp: false) }
        })
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.hide(hideApp: false) }
        })
    }
}
