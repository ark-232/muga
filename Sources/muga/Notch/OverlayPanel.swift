import AppKit
import SwiftUI

/// Lets the panel set the hit-test rect without knowing the hosting view's content type.
protocol InteractiveRectHosting: AnyObject {
    func setInteractiveRect(_ rect: CGRect)
    func setRightClickHandler(_ handler: @escaping (NSPoint) -> Void)
}

/// Hosting view that lets clicks fall through its transparent regions.
///
/// The obvious implementation — `super.hitTest(point) === self ? nil : hit` — does not work.
/// `NSHostingView` renders SwiftUI into layers rather than child `NSView`s, so `super.hitTest`
/// returns the host itself for *every* point inside its bounds, including points over real
/// content. That version silently rejected all clicks. We test against the content rect SwiftUI
/// measures and reports instead, which is the only thing that knows where the visible pixels are.
final class PassthroughHostingView<Content: View>: NSHostingView<Content>, InteractiveRectHosting {
    var interactiveRect: CGRect = .zero
    var onRightClick: ((NSPoint) -> Void)?

    func setInteractiveRect(_ rect: CGRect) { interactiveRect = rect }
    func setRightClickHandler(_ handler: @escaping (NSPoint) -> Void) { onRightClick = handler }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard interactiveRect.contains(point) else { return nil }
        return super.hitTest(point) ?? self
    }

    /// Right-click lives here rather than on the tracking view beneath, which returns nil from
    /// `hitTest` and therefore receives no mouse events at all — tracking areas fire
    /// independently of hit-testing, but `rightMouseDown` does not.
    ///
    /// This works even though the panel never becomes key: key status gates keyboard focus,
    /// not mouse delivery.
    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard interactiveRect.contains(point) else {
            super.rightMouseDown(with: event)
            return
        }
        onRightClick?(event.locationInWindow)
    }
}

/// Reports mouse enter/exit for a rect regardless of application activation state.
///
/// SwiftUI's `onHover` stops firing when the app is not active (FB11990170), and a menu-bar
/// agent is *never* the active app, so `onHover` would appear to work in a test harness and do
/// nothing in production. `NSTrackingArea` with `.activeAlways` is the only reliable route.
final class HoverTrackingView: NSView {
    var onHoverChange: ((Bool) -> Void)?
    /// Pointer position within the view, in AppKit (bottom-left origin) coordinates.
    ///
    /// Needed because per-ring hover cannot use SwiftUI's `.onHover`: that modifier stops
    /// firing when the app is inactive, and an agent app is never active. Which ring the
    /// pointer is over therefore has to be resolved from AppKit mouse tracking.
    var onMouseMove: ((NSPoint) -> Void)?
    var trackedRect: CGRect = .zero {
        didSet { if trackedRect != oldValue { rebuild() } }
    }
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        rebuild()
    }

    private func rebuild() {
        if let a = area { removeTrackingArea(a) }
        guard !trackedRect.isEmpty else { return }
        let a = NSTrackingArea(rect: trackedRect,
                               options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                               owner: self)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChange?(true)
        onMouseMove?(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) { onHoverChange?(false) }

    override func mouseMoved(with event: NSEvent) {
        onMouseMove?(convert(event.locationInWindow, from: nil))
    }

    // Sits behind the SwiftUI content; must never intercept left clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The floating panel that carries the slab.
///
/// `.nonactivatingPanel` is what keeps the user's editor focused when they glance at or click
/// the slab — the whole point of an ambient readout. There is still no SwiftUI scene equivalent
/// on macOS 26, so this stays AppKit.
final class OverlayPanel: NSPanel {
    let hoverView = HoverTrackingView()
    private(set) var host: NSView?

    init<Content: View>(placement: SlabPlacement, content: Content) {
        super.init(contentRect: placement.panelFrame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)

        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        backgroundColor = .clear
        isOpaque = false
        // SwiftUI draws its own layered shadows; AppKit's would outline the whole panel and
        // fight them.
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // Keep the slab out of screenshots, screen recordings and screen shares.
        //
        // Without this the overlay is captured like any other window, so anyone you present
        // to sees your usage percentages and spend — on a call, in a recorded demo, in every
        // Cmd-Shift-4. That is a privacy leak the user never opted into, and the default has
        // to be exclusion.
        sharingType = .none

        let size = placement.panelFrame.size
        let host = PassthroughHostingView(rootView: content)
        host.frame = CGRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        self.host = host

        let container = NSView(frame: CGRect(origin: .zero, size: size))
        hoverView.frame = container.bounds
        hoverView.autoresizingMask = [.width, .height]
        container.addSubview(hoverView)
        container.addSubview(host)
        contentView = container
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Applies the rect SwiftUI just measured to both the hover tracking area and the click
    /// hit-test region, so the two can never disagree about where the slab is.
    func updateInteractiveRect(_ rect: CGRect) {
        guard let container = contentView else { return }
        // SwiftUI reports global coordinates with a top-left origin; AppKit views are
        // bottom-left. Flip, then pad so the hover edge is forgiving.
        let flipped = CGRect(x: rect.minX,
                             y: container.bounds.height - rect.maxY,
                             width: rect.width,
                             height: rect.height)
        (host as? any InteractiveRectHosting)?.setInteractiveRect(flipped.insetBy(dx: -2, dy: -2))
        hoverView.trackedRect = flipped.insetBy(dx: -8, dy: -8)
    }

    /// Installs the context-menu handler on the hosting view.
    func setRightClickHandler(_ handler: @escaping (NSPoint) -> Void) {
        (host as? any InteractiveRectHosting)?.setRightClickHandler(handler)
    }

    func apply(_ placement: SlabPlacement) {
        setFrame(placement.panelFrame, display: false)
    }
}
