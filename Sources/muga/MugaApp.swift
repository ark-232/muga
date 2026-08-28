import SwiftUI
import AppKit
import ServiceManagement
import MugaKit

@main
struct MugaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // A SwiftUI App needs a scene, but every real surface here is AppKit-owned.
        //
        // Notably this is NOT a MenuBarExtra. On macOS 26 a SwiftUI app whose only scene is a
        // MenuBarExtra tears that scene down when the status item is hidden — by the user, or
        // by Control Center's blocklist — and then terminates itself because no scenes remain.
        // An NSStatusItem owned by the delegate cannot be killed that way.
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()

    private var panels: [OverlayPanel] = []
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var hoverTask: Task<Void, Never>?
    /// Watches for a click anywhere else while a detail is pinned open.
    private var outsideClickMonitor: Any?

    // MARK: Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        // No Dock icon, no app switcher entry. The slab is the interface.
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Headless design-iteration path: render component sheets and exit.
        if let i = CommandLine.arguments.firstIndex(of: "--render"),
           i + 1 < CommandLine.arguments.count {
            PreviewRender.run(into: CommandLine.arguments[i + 1])
            NSApp.terminate(nil)
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--export-deck"),
           i + 1 < CommandLine.arguments.count {
            PreviewRender.exportDeckAssets(into: CommandLine.arguments[i + 1])
            NSApp.terminate(nil)
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--export-icon"),
           i + 1 < CommandLine.arguments.count {
            PreviewRender.exportIconSet(into: CommandLine.arguments[i + 1])
            NSApp.terminate(nil)
            return
        }
        installStatusItem()

        // `Muga --settings` opens the settings window straight away. Useful for support ("run
        // this and check the Providers tab") and for verifying the window without driving a
        // modal NSMenu, which synthetic events cannot reach.
        // Recovery: forces the slab back on, for anyone who hid it and lost the menu bar icon.
        if CommandLine.arguments.contains("--show") {
            state.preferences.visibility = .always
            ensureStatusItemVisible()
        }

        if CommandLine.arguments.contains("--settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.openSettings()
            }
        }

        state.onPreferencesChanged = { [weak self] _ in self?.rebuildPanels() }
        rebuildPanels()
        state.startRefreshing()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildPanels() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.rebuildPanels()
                Task { await self?.state.refresh() }
            }
        }
    }

    /// Closing the Settings window must not take the agent with it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        state.stopRefreshing()
        hoverTask?.cancel()
        if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor) }
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
    }

    /// An accessory app gets no menu bar of its own, so Cmd-Q would otherwise do nothing.
    /// Installing a minimal main menu restores the shortcut users expect.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Settings…",
                        action: #selector(openSettings),
                        keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Muga",
                        action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")
        NSApp.mainMenu = main
    }

    // MARK: Status item — the control surface

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "gauge.with.needle",
                                     accessibilityDescription: "Muga")
        item.button?.image?.isTemplate = true
        item.menu = buildMenu()
        statusItem = item
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let header = NSMenuItem(title: "Muga", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        for provider in state.orderedProviders {
            let snap = state.snapshot(for: provider)
            let pct = snap.headlineWindow.map {
                $0.confidence.isExact ? "\($0.percent)%" : "~\($0.percent)%"
            } ?? "no data"
            let item = NSMenuItem(title: "\(provider.displayName): \(pct)",
                                  action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())

        // SlabVisibility is the fix for "it just hovers there with no way to get rid of it".
        let visibility = NSMenu()
        for option in SlabVisibility.allCases {
            let item = NSMenuItem(title: option.label,
                                  action: #selector(setVisibility(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = state.preferences.visibility == option ? .on : .off
            visibility.addItem(item)
        }
        let visibilityItem = NSMenuItem(title: "Show Slab", action: nil, keyEquivalent: "")
        visibilityItem.submenu = visibility
        menu.addItem(visibilityItem)

        let refresh = NSMenuItem(title: "Refresh Now", action: #selector(refreshNow),
                                 keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)

        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings),
                                  keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let quit = NSMenuItem(title: "Quit Muga", action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    @objc private func setVisibility(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let option = SlabVisibility(rawValue: raw) else { return }

        // Choosing Hidden removes the only on-screen surface this app has. If the menu bar item
        // is also hidden — Bartender and Ice both hide unknown items by default — there is then
        // no way back in without editing defaults from a terminal. Warn once, and make sure the
        // status item is actually visible before allowing it.
        if option == .hidden {
            let alert = NSAlert()
            alert.messageText = "Hide the slab?"
            alert.informativeText = """
                Muga will keep running with no window and no slab. The only way back is this                 menu bar icon.

                If a menu bar manager hides it, reopen Muga from Terminal with:
                    open -a Muga --args --settings
                """
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Hide Slab")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else {
                statusItem?.menu = buildMenu()
                return
            }
        }

        state.preferences.visibility = option
        // Never leave the user with nothing to click.
        if option == .hidden { ensureStatusItemVisible() }
        statusItem?.menu = buildMenu()
    }

    /// Guarantees a control surface exists.
    ///
    /// The status item is the last affordance when the slab is hidden, so it is recreated if it
    /// was ever torn down and its length is forced back to visible.
    private func ensureStatusItemVisible() {
        if statusItem == nil { installStatusItem() }
        statusItem?.isVisible = true
        statusItem?.length = NSStatusItem.variableLength
    }

    @objc private func refreshNow() {
        Task { await state.refresh(); statusItem?.menu = buildMenu() }
    }

    // MARK: Settings

    /// Hand-rolled rather than the `Settings` scene.
    ///
    /// `openSettings` and `SettingsLink` are documented no-ops for accessory (LSUIElement) apps
    /// on macOS 26 — there is no foreground SwiftUI window for the action to anchor to. Owning
    /// the window directly is both reliable and lets us restore the activation policy on close.
    @objc func openSettings() {
        if let existing = settingsWindow {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Metrics.windowWidth, height: Metrics.windowHeight),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Muga Settings"
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: SettingsRootView(state: state))
        window.delegate = self
        settingsWindow = window

        // Briefly become a regular app so the window can take focus and appear in the Dock
        // while it is open; the policy is restored when it closes.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Panels

    func rebuildPanels() {
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()

        guard state.preferences.visibility != .hidden else { return }

        for screen in SlabGeometry.targetScreens(allDisplays: false) {
            let placement = SlabGeometry.placement(for: screen, preferences: state.preferences)

            // The content must report its measured rect to the panel that hosts it, and the
            // panel needs content to exist first. A box breaks the cycle without a retain loop.
            let box = PanelBox()
            let root = OverlayRootView(state: state) { rect in
                MainActor.assumeIsolated { box.panel?.updateInteractiveRect(rect) }
            }
            let panel = OverlayPanel(placement: placement, content: root)
            box.panel = panel

            panel.hoverView.onHoverChange = { [weak self] inside in
                MainActor.assumeIsolated { self?.handleHover(inside) }
            }
            panel.hoverView.onMouseMove = { [weak self, weak panel] point in
                MainActor.assumeIsolated {
                    guard let self, panel != nil else { return }
                    // The tracking view is flipped, so this is already top-left origin.
                    let provider = self.state.provider(atSlabY: point.y)
                    if provider != self.state.hoveredProvider {
                        self.state.hoverProvider(provider)
                    }
                }
            }
            // Right-click works here even though the panel never becomes key: key status gates
            // keyboard focus, not mouse delivery.
            panel.setLeftClickHandler { [weak self, weak panel] point in
                MainActor.assumeIsolated {
                    guard let self, panel != nil else { return }
                    // Already top-left origin: the hosting view is flipped.
                    guard let provider = self.state.provider(atSlabY: point.y) else { return }
                    self.state.toggleDetail(for: provider)
                    self.updateOutsideClickMonitor()
                }
            }
            panel.setRightClickHandler { [weak self, weak panel] location in
                MainActor.assumeIsolated {
                    guard let self, let panel, let view = panel.contentView else { return }
                    self.buildMenu().popUp(positioning: nil,
                                           at: view.convert(location, from: nil),
                                           in: view)
                }
            }
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }

    /// Dismisses a pinned detail when the user clicks away.
    ///
    /// The panel never becomes key, so it receives no keyDown and Escape cannot reach it. A
    /// global monitor is the only way to notice a click that lands somewhere else — and it is
    /// observation only: the event is not consumed, so whatever the user actually clicked still
    /// gets it.
    private func updateOutsideClickMonitor() {
        let pinned = state.detailProvider != nil
        if pinned, outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.state.closeDetail()
                    self.updateOutsideClickMonitor()
                }
            }
        } else if !pinned, let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    /// Hover drives both the callout and the minimise state, with deliberately asymmetric
    /// delays: 300ms to reveal, 100ms to retract.
    ///
    /// Below about 250ms the reveal fires on a pointer merely crossing the screen edge on its
    /// way somewhere else. A slow retract, meanwhile, leaves the slab sitting over content the
    /// user has already moved on to. Both reference implementations in this genre converge on
    /// these same two numbers.
    private func handleHover(_ inside: Bool) {
        hoverTask?.cancel()
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: inside ? Theme.hoverOpenDelay : Theme.hoverCloseDelay)
            guard !Task.isCancelled, let self else { return }
            self.state.isPointerInside = inside
            if !inside { self.state.dismissCallout() }
        }
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        settingsWindow = nil
        // Back to being invisible.
        NSApp.setActivationPolicy(.accessory)
    }
}

/// Breaks the content-needs-panel / panel-needs-content cycle without a retain loop.
@MainActor
final class PanelBox {
    weak var panel: OverlayPanel?
}
