import SwiftUI
import AppKit
import MugaKit

@main
struct MugaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // An agent app still needs one scene. Settings is the conventional choice; the real UI
        // is the panel the delegate manages.
        Settings {
            SettingsView(state: delegate.state)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var panels: [NotchPanel] = []
    private var hoverTask: Task<Void, Never>?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // No Dock icon, no menu bar presence of its own — the pill is the whole interface.
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildPanels()
        state.startRefreshing()

        // Rebuild on display changes: connecting a monitor, changing resolution, or waking can
        // all move or remove the screen the pill was anchored to.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.buildPanels() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.buildPanels()
                Task { await self?.state.refresh() }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.stopRefreshing()
        hoverTask?.cancel()
    }

    private func buildPanels() {
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()

        for screen in NotchGeometry.targetScreens(allDisplays: false) {
            let placement = NotchGeometry.placement(for: screen)

            // The content needs to report its measured rect back to the panel that hosts it,
            // and the panel needs the content to exist first. A box breaks the cycle without
            // leaking: the closure holds the box, the box weakly holds the panel.
            let box = PanelBox()
            let root = NotchRootView(state: state) { rect in
                MainActor.assumeIsolated { box.panel?.updateInteractiveRect(rect) }
            }
            let panel = NotchPanel(placement: placement, screen: screen, content: root)
            box.panel = panel

            panel.hoverView.onHoverChange = { [weak self] inside in
                MainActor.assumeIsolated { self?.handleHover(inside) }
            }
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }

    private func handleHover(_ inside: Bool) {
        hoverTask?.cancel()
        if inside {
            hoverTask = Task { [weak self] in
                try? await Task.sleep(for: Theme.hoverDelay)
                guard !Task.isCancelled, let self else { return }
                withAnimation(Theme.peek) { self.state.isHovering = true }
            }
        } else {
            withAnimation(Theme.collapse) {
                state.isHovering = false
                state.isExpanded = false
            }
        }
    }
}

/// Breaks the content-needs-panel / panel-needs-content cycle without a retain loop.
@MainActor
final class PanelBox {
    weak var panel: NotchPanel?
}

struct SettingsView: View {
    let state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Muga").font(.title2.weight(.semibold))
            Text("See the line before you cross it.")
                .foregroundStyle(.secondary)
            Divider()
            if let last = state.lastRefresh {
                Text("Last read \(last.formatted(.dateTime.hour().minute().second()))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Reading local Claude Code transcripts only. No credentials are accessed.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 360)
    }
}
