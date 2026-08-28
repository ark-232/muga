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

    /// Delay before hover counts, so crossing the edge with the pointer doesn't fire it.
    static let hoverDelay: Duration = .milliseconds(120)
    /// Visual updates per second for live counters; the stream can move far faster.
    static let counterUpdatesPerSecond: Double = 6

    // MARK: Slab geometry (points; reference measured at ~3.2 px per point)

    static let slabWidth: CGFloat = 58
    static let slabEdgeRadius: CGFloat = 28      // concave, meets the screen edge
    static let slabLeadingRadius: CGFloat = 30   // convex shoulder; the two sum to the slab width
    static let slabTopPadding: CGFloat = 20
    static let slabBottomPadding: CGFloat = 20

    // MARK: Ring geometry

    static let ringOuter: CGFloat = 34           // track + arc diameter
    static let ringStroke: CGFloat = 4
    static let ringFace: CGFloat = 25            // inner dark disc
    static let markSize: CGFloat = 15
    static let percentFont: CGFloat = 13
    static let groupSpacing: CGFloat = 22        // between one ring group and the next
    static let percentGap: CGFloat = 5           // ring bottom to its percentage

    // MARK: Callout

    static let calloutCorner: CGFloat = 14
    static let calloutWidth: CGFloat = 268
    static let calloutTailWidth: CGFloat = 13
    static let calloutGap: CGFloat = 6           // callout trailing edge to slab leading edge

    // MARK: Colour — sampled from the reference, not approximated
    //
    // These are saturated, near-neon values. Muted brand-ish tones read as dull next to them,
    // which is exactly how the first version went wrong.

    static let slabFill = Color.black
    static let ringTrack = Color(red: 0.227, green: 0.227, blue: 0.227)   // #3A3A3A
    static let ringFaceFill = Color(red: 0.110, green: 0.110, blue: 0.110) // #1C1C1C
    static let calloutFill = Color(red: 0.043, green: 0.043, blue: 0.043)
    static let barTrack = Color(red: 0.196, green: 0.196, blue: 0.196)
    static let primaryText = Color.white
    static let secondaryText = Color.white.opacity(0.55)

    /// Past the end of the ramp. Distinct from the merely-busy orange beside it.
    static let overBudget = Color(red: 1.0, green: 0.16, blue: 0.16)

    /// Arc colour as a function of **how much headroom is left**, not of which provider it is.
    ///
    /// This is the single most important colour decision in the app, and reading the reference
    /// carefully is what settled it: there, Claude at 73% is orange, OpenAI at 21% is green and
    /// the third at 52% is yellow — and in the callout a 7% bar is green while a 73% bar is
    /// orange. The hue is a traffic light, not a brand palette.
    ///
    /// Making colour semantic means a glance at the slab answers "am I fine?" without reading a
    /// single number, which is the entire job. Per-provider colours looked tidy and told the
    /// user nothing.
    ///
    /// Stops, sampled from the reference: green #00FF89, yellow #F0FF00, orange-red #FF3C00.
    static func headroomColor(_ utilization: Double) -> Color {
        let u = min(max(utilization, 0), 1)
        let green  = (r: 0.00, g: 1.00, b: 0.537)
        let yellow = (r: 0.94, g: 1.00, b: 0.00)
        let orange = (r: 1.00, g: 0.235, b: 0.00)

        func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
        func mix(_ c1: (r: Double, g: Double, b: Double),
                 _ c2: (r: Double, g: Double, b: Double), _ t: Double) -> Color {
            Color(red: lerp(c1.r, c2.r, t), green: lerp(c1.g, c2.g, t), blue: lerp(c1.b, c2.b, t))
        }

        if u < 0.5 {
            // Hold green through the comfortable range rather than drifting immediately, so
            // "plenty left" reads as one state instead of a gradient.
            let t = max(0, (u - 0.25)) / 0.25
            return mix(green, yellow, min(t, 1))
        }
        let t = (u - 0.5) / 0.3
        return mix(yellow, orange, min(t, 1))
    }

    /// Over budget goes hard red, past the end of the ramp, so it cannot be mistaken for the
    /// merely-busy orange next to it.
    static func arc(for provider: Provider, utilization: Double) -> Color {
        utilization >= 1 ? overBudget : headroomColor(utilization)
    }

    /// Retained for the model rows in the callout, where a per-provider tint is still the right
    /// cue because the value being shown is a share, not a headroom.
    static func arcColor(for provider: Provider) -> Color {
        switch provider {
        case .claude: Color(red: 1.0, green: 0.44, blue: 0.20)
        case .codex:  Color(red: 0.25, green: 0.85, blue: 0.60)
        }
    }
}
