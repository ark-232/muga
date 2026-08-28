import AppKit
import SwiftUI

/// Lets the panel set the hit-test rect without knowing the hosting view's content type.
protocol InteractiveRectHosting: AnyObject {
    func setInteractiveRect(_ rect: CGRect)
    func setRightClickHandler(_ handler: @escaping (NSPoint) -> Void)
    func setLeftClickHandler(_ handler: @escaping (NSPoint) -> Void)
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
    /// Left-click position, so the provider under the pointer can be resolved the same way
    /// hover resolves it.
    var onLeftClick: ((NSPoint) -> Void)?

    func setInteractiveRect(_ rect: CGRect) { interactiveRect = rect }
    func setRightClickHandler(_ handler: @escaping (NSPoint) -> Void) { onRightClick = handler }
    func setLeftClickHandler(_ handler: @escaping (NSPoint) -> Void) { onLeftClick = handler }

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

    /// Clicks are resolved from the pointer's Y against the ring anchors, exactly as hover is.
    ///
    /// A SwiftUI `onTapGesture` on each ring only covers the ring's own frame, so clicking the
    /// slab's padding — a third of its area, and the easiest place to hit — did nothing. Going
    /// through AppKit makes the whole slab a target and keeps click and hover from disagreeing
    /// about which provider is under the pointer.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard interactiveRect.contains(point) else {
            super.mouseDown(with: event)
            return
        }
        onLeftClick?(point)
    }
}

/// Reports mouse enter/exit for a rect regardless of application activation state.
///
/// SwiftUI's `onHover` stops firing when the app is not active (FB11990170), and a menu-bar
/// agent is *never* the active app, so `onHover` would appear to work in a test harness and do
/// nothing in production. `NSTrackingArea` with `.activeAlways` is the only reliable route.
final class HoverTrackingView: NSView {
    /// Share SwiftUI's top-left origin.
    ///
    /// This is why hovering the lower ring reported the upper provider: `NSHostingView` is
    /// flipped and a plain `NSView` is not, so the identical "which ring is under the pointer"
    /// maths ran on two different coordinate systems. In the unflipped one a low ring produces
    /// a small y, which then matched the topmost anchor. Flipping here makes every mouse path
    /// in the panel agree, instead of correcting for the difference at each call site.
    override var isFlipped: Bool { true }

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
        // NOT .inVisibleRect. That option makes AppKit ignore the supplied rect and track the
        // view's whole visible bounds — here the entire panel, which is far wider than the
        // slab — so hover fired while the pointer was still nowhere near it.
        let a = NSTrackingArea(rect: trackedRect,
                               options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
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
        // Off by default on NSWindow. Without it `mouseMoved` never arrives, so hover freezes
        // on whichever ring the pointer happened to be nearest when it crossed the slab's edge
        // and never updates as it travels down — which reads as the rings being swapped.
        acceptsMouseMovedEvents = true
        // Keep the slab out of screenshots, screen recordings and screen shares.
        //
        // Without this the overlay is captured like any other window, so anyone you present to
        // sees your usage percentages and spend — on a call, in a recorded demo, in every
        // Cmd-Shift-4. That is a leak the user never opted into, so exclusion is the default.
        //
        // MUGA_ALLOW_CAPTURE exists only so the app can be screenshotted while it is being
        // built; the exclusion is otherwise absolute, and that includes hiding it from the
        // developer's own tooling.
        if ProcessInfo.processInfo.environment["MUGA_ALLOW_CAPTURE"] == nil {
            sharingType = .none
        }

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
        // Both the hosting view and the tracking view are flipped, so the rect SwiftUI
        // measured can be used as-is. Padding makes the hover edge forgiving.
        (host as? any InteractiveRectHosting)?.setInteractiveRect(rect.insetBy(dx: -2, dy: -2))
        hoverView.trackedRect = rect.insetBy(dx: -8, dy: -8)
    }

    /// Installs the context-menu handler on the hosting view.
    func setRightClickHandler(_ handler: @escaping (NSPoint) -> Void) {
        (host as? any InteractiveRectHosting)?.setRightClickHandler(handler)
    }

    func setLeftClickHandler(_ handler: @escaping (NSPoint) -> Void) {
        (host as? any InteractiveRectHosting)?.setLeftClickHandler(handler)
    }

    func apply(_ placement: SlabPlacement) {
        setFrame(placement.panelFrame, display: false)
    }
}
