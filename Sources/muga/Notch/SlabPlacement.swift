import AppKit
import MugaKit

/// Where the slab sits on a given screen.
struct SlabPlacement: Equatable {
    /// Rect the panel should occupy, in AppKit screen coordinates (origin bottom-left).
    var panelFrame: CGRect
    /// Which side the slab hugs, after resolving `.besideNotch` on a display with no notch.
    var resolvedEdge: SlabEdge
    var hasNotch: Bool
}

enum SlabGeometry {
    /// Panel is sized for the largest state it can reach — slab plus callout — so content can
    /// animate inside a fixed frame rather than resizing the window, which would fight the
    /// SwiftUI spring.
    static let panelWidth: CGFloat = Theme.slabWidth + Theme.calloutWidth
        + Theme.calloutTailWidth + Theme.calloutGap + 40
    /// Tall enough for the slab plus a pinned detail callout, which is considerably taller
    /// than the hover peek.
    static let panelHeight: CGFloat = 860

    static func menuBarHeight(of screen: NSScreen) -> CGFloat {
        let inset = screen.safeAreaInsets.top
        if inset > 0 { return inset }
        let delta = screen.frame.maxY - screen.visibleFrame.maxY
        return delta > 0 ? min(delta, 38) : NSStatusBar.system.thickness
    }

    static func hasNotch(_ screen: NSScreen) -> Bool { screen.safeAreaInsets.top > 0 }

    /// Resolves the placement for a screen and the user's preference.
    ///
    /// `verticalOffset` is measured from the vertical centre of the usable area, positive
    /// downward, which is how the settings slider presents it.
    static func placement(for screen: NSScreen,
                          preferences: Preferences) -> SlabPlacement {
        let frame = screen.frame
        let notch = hasNotch(screen)
        var edge = preferences.edge
        // A notch-relative placement is meaningless on a display without one.
        if edge == .besideNotch && !notch { edge = .rightEdge }

        let size = CGSize(width: panelWidth, height: panelHeight)

        switch edge {
        case .besideNotch:
            // Sit just under the menu bar. The panel is deliberately tall so a pinned detail
            // has somewhere to go; the slab itself stays anchored at the top of it.
            let bar = menuBarHeight(of: screen)
            let available = frame.height - bar - 12
            let height = min(size.height, available)
            let origin = CGPoint(x: frame.maxX - size.width,
                                 y: frame.maxY - bar - height)
            return SlabPlacement(
                panelFrame: CGRect(origin: origin,
                                   size: CGSize(width: size.width, height: height)),
                resolvedEdge: edge, hasNotch: notch)

        case .rightEdge:
            let centreY = frame.midY - preferences.verticalOffset
            let origin = CGPoint(x: frame.maxX - size.width,
                                 y: clampY(centreY - size.height / 2, size: size, in: frame))
            return SlabPlacement(panelFrame: CGRect(origin: origin, size: size),
                                 resolvedEdge: edge, hasNotch: notch)

        case .leftEdge:
            let centreY = frame.midY - preferences.verticalOffset
            let origin = CGPoint(x: frame.minX,
                                 y: clampY(centreY - size.height / 2, size: size, in: frame))
            return SlabPlacement(panelFrame: CGRect(origin: origin, size: size),
                                 resolvedEdge: edge, hasNotch: notch)
        }
    }

    /// Keeps the slab clear of the menu bar and the very bottom of the display, so its concave
    /// curves never collide with the hardware corner radius.
    private static func clampY(_ y: CGFloat, size: CGSize, in frame: CGRect) -> CGFloat {
        let topLimit = frame.maxY - 40 - size.height
        let bottomLimit = frame.minY + 24
        // A panel taller than the usable area cannot satisfy both limits; prefer the top so the
        // slab never slides under the menu bar.
        guard topLimit > bottomLimit else { return topLimit }
        return min(max(y, bottomLimit), topLimit)
    }

    static func targetScreens(allDisplays: Bool) -> [NSScreen] {
        allDisplays ? NSScreen.screens : (NSScreen.main.map { [$0] } ?? [])
    }
}
