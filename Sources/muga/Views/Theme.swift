import SwiftUI
import MugaKit

/// Visual constants. Centralised because the design has exact targets — sampled from the
/// reference rather than eyeballed — and scattering them across views is how a spec rots.
/// See DESIGN.md for the measurements these come from.
enum Theme {

    // MARK: Motion
    //
    // Spring(duration:bounce:) per WWDC23. The response/dampingFraction form is superseded.

    /// Slab <-> callout. Under the 300ms ceiling, with enough bounce to feel physical.
    static let expand = Animation.spring(duration: 0.30, bounce: 0.22)
    /// Collapsing is faster and flatter; getting out of the way should not perform.
    static let collapse = Animation.spring(duration: 0.24, bounce: 0.06)
    /// Ring values settling. Slower and smooth: this is data arriving, not a gesture.
    static let ringValue = Animation.smooth(duration: 0.55)
    /// Counter rolls. Snappy so digits read mechanical rather than floaty.
    static let counter = Animation.snappy(duration: 0.28)
    static let peek = Animation.spring(duration: 0.22, bounce: 0.12)

    /// Reveal and retract, matching the constants the notch-app genre converged on.
    ///
    /// boring.notch opens with response 0.42 / damping 0.8 and closes with 0.45 / 1.0. The
    /// asymmetry is the point: a slight overshoot on the way out reads as physical, while any
    /// bounce on the way back in reads as a glitch.
    static let reveal = Animation.spring(duration: 0.42, bounce: 0.20)
    static let retract = Animation.spring(duration: 0.45, bounce: 0)

    /// Content fades in after the container has mostly settled, rather than with it.
    static let contentReveal = Animation.easeOut(duration: 0.18).delay(0.12)

    /// Delay before hover counts.
    ///
    /// 300ms out, 100ms back. Below ~250ms the reveal fires on a pointer merely crossing the
    /// edge on its way elsewhere; a long retract delay would leave the slab covering content the
    /// user has already moved on to. Both reference apps land on these same numbers.
    static let hoverOpenDelay: Duration = .milliseconds(300)
    static let hoverCloseDelay: Duration = .milliseconds(100)
    static let hoverDelay: Duration = .milliseconds(120)

    /// Width of the collapsed sliver. Never zero: the genre keeps a permanently visible
    /// silhouette because an invisible hover target is undiscoverable — the user has no way to
    /// remember the thing is there.
    static let sliverWidth: CGFloat = 10
    /// Visual updates per second for live counters; the stream can move far faster.
    static let counterUpdatesPerSecond: Double = 6

    // MARK: Slab geometry (points; reference measured at ~3.2 px per point)

    static let slabWidth: CGFloat = 58
    static let slabEdgeRadius: CGFloat = 30      // concave, meets the screen edge
    static let slabLeadingRadius: CGFloat = 28   // convex shoulder; the two sum to the slab width
    static let slabTopPadding: CGFloat = 34
    static let slabBottomPadding: CGFloat = 34

    // MARK: Ring geometry

    static let ringOuter: CGFloat = 34           // track + arc diameter
    static let ringStroke: CGFloat = 4
    static let ringFace: CGFloat = 25            // inner dark disc
    static let markSize: CGFloat = 15
    static let percentFont: CGFloat = 13
    static let groupSpacing: CGFloat = 30        // between one ring group and the next
    static let percentGap: CGFloat = 5           // ring bottom to its percentage

    // MARK: Callout

    static let calloutCorner: CGFloat = 14
    static let calloutWidth: CGFloat = 268
    static let calloutTailWidth: CGFloat = 13
    static let calloutGap: CGFloat = 6           // callout trailing edge to slab leading edge

    // MARK: Colour
    //
    // Values live in Palette.swift, built in OKLCH. See there for why the previous ramp read
    // as sickly and why pure black was wrong.

    static let slabFill = Surface.slab
    static let ringTrack = Surface.track
    static let ringFaceFill = Surface.face
    static let calloutFill = Surface.callout
    static let barTrack = Surface.track
    static let primaryText = Surface.textPrimary
    static let secondaryText = Surface.textSecondary
    static let tertiaryText = Surface.textTertiary
    static let hairline = Surface.hairline

    static let overBudget = Severity.overBudget

    /// Severity by headroom, interpolated perceptually.
    static func headroomColor(_ utilization: Double) -> Color { Severity.color(utilization) }

    /// Second encoding channel: the arc thickens as headroom runs out, so severity survives
    /// total colour blindness and a greyscale screenshot.
    static func strokeWidth(for utilization: Double) -> CGFloat {
        switch utilization {
        case ..<0.75: ringStroke
        case ..<0.90: ringStroke + 0.8
        default:      ringStroke + 1.8
        }
    }

    /// Third channel: the numeral gets heavier near the limit.
    static func percentWeight(for utilization: Double) -> Font.Weight {
        utilization >= 0.90 ? .bold : .semibold
    }

    static func arc(for provider: Provider, utilization: Double) -> Color {
        utilization >= 1 ? overBudget : headroomColor(utilization)
    }

    /// Per-provider tint, still used where the value is a share rather than a severity.
    static func arcColor(for provider: Provider) -> Color {
        switch provider {
        case .claude: OK.color(OK.lch(0.70, 0.170, 45))
        case .codex:  OK.color(OK.lch(0.74, 0.150, 155))
        }
    }
}
