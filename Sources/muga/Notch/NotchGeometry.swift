import AppKit

/// Where the pill can live on a given screen.
///
/// The app is notch-first but must never be useless on a Mac mini, an iMac, or an external
/// display — that fallback is the difference between "clever" and "shipped". `safeAreaInsets.top`
/// is the authoritative notch test: it is `0` on every non-notched display, including when a
/// notched MacBook drives an external monitor.
enum NotchPlacement: Equatable {
    /// A physical notch exists. The pill hangs off the right of it, inside `auxiliaryTopRightArea`.
    case besideNotch(notch: CGRect, rightArea: CGRect)
    /// No notch. The pill floats under the menu bar at the top-right instead.
    case floatingPill(anchor: CGRect)

    var hasNotch: Bool {
        if case .besideNotch = self { return true }
        return false
    }
}

enum NotchGeometry {

    /// Height of the menu bar on this screen, derived rather than hardcoded. On a notched
    /// display the notch is exactly as tall as the menu bar area; on others we fall back to
    /// the difference between the full frame and the visible frame's top edge.
    static func menuBarHeight(of screen: NSScreen) -> CGFloat {
        let inset = screen.safeAreaInsets.top
        if inset > 0 { return inset }
        let visibleTop = screen.visibleFrame.maxY
        let frameTop = screen.frame.maxY
        let delta = frameTop - visibleTop
        // visibleFrame excludes the menu bar; when the Dock is on top this over-reports, so clamp.
        return delta > 0 ? min(delta, 38) : NSStatusBar.system.thickness
    }

    /// Resolves where to draw on a given screen.
    ///
    /// Coordinates are AppKit screen coordinates (origin bottom-left, y increasing upward),
    /// which is why the notch rect is computed down from `frame.maxY` rather than up from zero.
    static func placement(for screen: NSScreen) -> NotchPlacement {
        let frame = screen.frame
        let barHeight = menuBarHeight(of: screen)

        // A notched display reports non-zero top inset AND publishes the two auxiliary rects
        // flanking the cutout. Require the inset; the auxiliary rects are advisory because
        // they have been observed nil in edge cases (mirrored displays, some sleep/wake races).
        guard screen.safeAreaInsets.top > 0 else {
            let anchor = CGRect(x: frame.maxX - 240,
                                y: frame.maxY - barHeight - 4,
                                width: 220,
                                height: barHeight)
            return .floatingPill(anchor: anchor)
        }

        let left = screen.auxiliaryTopLeftArea
        let right = screen.auxiliaryTopRightArea

        // Derive the cutout from the gap between the two auxiliary areas when both are present.
        // Falling back to a centred estimate keeps us correct if either is nil.
        let notchRect: CGRect
        if let l = left, let r = right {
            let notchWidth = max(0, r.minX - l.maxX)
            notchRect = CGRect(x: l.maxX,
                               y: frame.maxY - barHeight,
                               width: notchWidth,
                               height: barHeight)
        } else {
            let estimatedWidth: CGFloat = 200
            notchRect = CGRect(x: frame.midX - estimatedWidth / 2,
                               y: frame.maxY - barHeight,
                               width: estimatedWidth,
                               height: barHeight)
        }

        let rightArea = right ?? CGRect(x: notchRect.maxX,
                                        y: frame.maxY - barHeight,
                                        width: frame.maxX - notchRect.maxX,
                                        height: barHeight)

        return .besideNotch(notch: notchRect, rightArea: rightArea)
    }

    /// Every screen we should draw a pill on. Multi-display users get one per display only if
    /// they ask for it; the default is the screen that owns the menu bar, because three pills
    /// across three monitors is clutter, not a feature.
    static func targetScreens(allDisplays: Bool) -> [NSScreen] {
        guard allDisplays else {
            // NSScreen.screens.first is the display with the menu bar in AppKit's ordering.
            return NSScreen.screens.first.map { [$0] } ?? []
        }
        return NSScreen.screens
    }
}
