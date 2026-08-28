import AppKit
import SwiftUI

/// Hosting view that lets clicks fall through its transparent regions.
///
/// The panel is sized for the largest state it can reach, so most of it is empty most of the
/// time. Without this, that empty area would swallow every click meant for the window beneath.
///
/// The obvious implementation — `super.hitTest(point) === self ? nil : hit` — does not work.
/// `NSHostingView` renders SwiftUI into layers rather than child `NSView`s, so `super.hitTest`
/// returns the host itself for *every* point inside its bounds, including points over real
/// content. That version silently rejected all clicks. Instead we test against the content rect
/// SwiftUI measures and reports back, which is the only thing that actually knows where the
/// visible pixels are.
/// Lets `NotchPanel` set the hit-test rect without knowing the hosting view's content type.
protocol InteractiveRectHosting: AnyObject {
    func setInteractiveRect(_ rect: CGRect)
}

final class PassthroughHostingView<Content: View>: NSHostingView<Content>, InteractiveRectHosting {
    func setInteractiveRect(_ rect: CGRect) { interactiveRect = rect }

    /// Bounds of the visible content, in this view's coordinate space. Empty means "nothing
    /// interactive yet", which correctly passes everything through.
    var interactiveRect: CGRect = .zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard interactiveRect.contains(point) else { return nil }
        return super.hitTest(point) ?? self
    }
}

/// Reports mouse enter/exit for a specific rect, regardless of application activation state.
///
/// SwiftUI's `onHover` stops firing when the app is not active (FB11990170). A menu-bar agent
/// is *never* the active app, so `onHover` would appear to work in a test harness and then do
/// nothing in production. `NSTrackingArea` with `.activeAlways` is the only reliable route.
final class HoverTrackingView: NSView {
    var onHoverChange: ((Bool) -> Void)?
    /// The sub-rect that should respond to hover — the visible content, not the whole panel.
    var trackedRect: CGRect = .zero {
        didSet { if trackedRect != oldValue { rebuildTrackingArea() } }
    }

    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        rebuildTrackingArea()
    }

    private func rebuildTrackingArea() {
        if let existing = trackingArea { removeTrackingArea(existing) }
        guard !trackedRect.isEmpty else { return }
        let area = NSTrackingArea(
            rect: trackedRect,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { onHoverChange?(true) }
    override func mouseExited(with event: NSEvent)  { onHoverChange?(false) }

    // The tracking view sits behind the SwiftUI content and must never intercept clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The floating panel that carries the pill.
///
/// `.nonactivatingPanel` is what keeps the user's editor focused when they glance at or click
/// the pill — the whole point of an ambient readout. There is still no SwiftUI scene equivalent
/// on macOS 26, so this stays AppKit.
final class NotchPanel: NSPanel {

    /// Sized for the largest state it can reach; content animates inside a fixed frame rather
    /// than resizing the window, which avoids the geometry jerk that window-frame animation
    /// produces against a SwiftUI spring.
    ///
    /// Must comfortably exceed the tallest content or SwiftUI compresses the stack and silently
    /// clips from the top — which cost an hour of confusion when the panel header vanished.
    /// The generous margin also gives the drop shadow room to render instead of being cut off.
    static let panelSize = CGSize(width: 400, height: 700)

    let hoverView = HoverTrackingView()
    /// Type-erased so the panel does not have to be generic over its content.
    private(set) var host: NSView?

    /// Applies the content rect SwiftUI just measured to both the hover tracking area and the
    /// click hit-test region, so the two can never disagree about where the pill is.
    func updateInteractiveRect(_ rect: CGRect) {
        guard let container = contentView else { return }
        // SwiftUI reports global coordinates with a top-left origin; AppKit views are
        // bottom-left. Flip, then pad slightly so the hover edge is forgiving.
        let flipped = CGRect(x: rect.minX,
                             y: container.bounds.height - rect.maxY,
                             width: rect.width,
                             height: rect.height)
        (host as? any InteractiveRectHosting)?.setInteractiveRect(flipped)
        hoverView.trackedRect = flipped.insetBy(dx: -6, dy: -6)
    }

    init<Content: View>(placement: NotchPlacement, screen: NSScreen, content: Content) {
        super.init(
            contentRect: CGRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        // Above the menu bar, which is where the notch lives.
        level = .statusBar
        // Present on every Space, survives another app going full-screen, and does not
        // participate in Cmd-` window cycling.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false            // SwiftUI draws its own; AppKit's would outline the whole panel
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none    // all motion is SwiftUI's

        let host = PassthroughHostingView(rootView: content)
        host.frame = CGRect(origin: .zero, size: Self.panelSize)
        host.autoresizingMask = [.width, .height]
        self.host = host

        let container = NSView(frame: CGRect(origin: .zero, size: Self.panelSize))
        hoverView.frame = container.bounds
        hoverView.autoresizingMask = [.width, .height]
        container.addSubview(hoverView)
        container.addSubview(host)
        contentView = container

        reposition(for: placement, on: screen)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Anchors the panel so its top-right sits just below the menu bar, to the right of the
    /// notch. Content inside is aligned top-trailing, so the pill lands directly beside the
    /// cutout no matter how large the panel is.
    func reposition(for placement: NotchPlacement, on screen: NSScreen) {
        let frameRect = screen.frame
        let barHeight = NotchGeometry.menuBarHeight(of: screen)

        let rightEdge: CGFloat
        switch placement {
        case let .besideNotch(notch, _):
            // Sit just right of the cutout, offset by the pill's own width so it hangs beside
            // rather than under it.
            rightEdge = min(frameRect.maxX, notch.maxX + 88)
        case let .floatingPill(anchor):
            rightEdge = anchor.maxX
        }

        let origin = CGPoint(
            x: rightEdge - Self.panelSize.width,
            y: frameRect.maxY - barHeight - Self.panelSize.height
        )
        setFrame(CGRect(origin: origin, size: Self.panelSize), display: false)
    }
}
