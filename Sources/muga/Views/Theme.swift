import SwiftUI
import MugaKit

/// Visual constants. Centralised because the motion contract in PLAN/README specifies exact
/// numbers, and scattering them across views is how a design spec quietly rots.
enum Theme {

    // MARK: Motion
    //
    // Built with Spring(duration:bounce:) per WWDC23 "Animate with springs". The older
    // response/dampingFraction form is superseded and deliberately not used.

    /// Pill <-> panel. Duration 0.30 sits under the 300ms ceiling; a little bounce gives the
    /// panel weight without wobbling.
    static let expand = Animation.spring(duration: 0.30, bounce: 0.22)
    /// Collapsing is faster and flatter — getting out of the way should not perform.
    static let collapse = Animation.spring(duration: 0.24, bounce: 0.06)
    /// Ring value changes. Slower and smooth: this is data settling, not a UI gesture.
    static let ringValue = Animation.smooth(duration: 0.55)
    /// Counter rolls. Snappy so digits feel mechanical rather than floaty.
    static let counter = Animation.snappy(duration: 0.28)
    /// Hover peek.
    static let peek = Animation.spring(duration: 0.22, bounce: 0.12)

    /// Delay before a hover counts, so crossing the notch with the pointer doesn't fire the
    /// panel. boring.notch exposes the same control; 0.12s is the default there and here.
    static let hoverDelay: Duration = .milliseconds(120)

    /// Visual updates per second for live counters. The stream can move far faster; animating
    /// every delta reads as jitter rather than life.
    static let counterUpdatesPerSecond: Double = 6

    // MARK: Geometry
    static let ringSize: CGFloat = 26          // collapsed, per the "never segment below 40pt" rule
    static let ringLineWidth: CGFloat = 3
    static let donutSize: CGFloat = 104        // expanded tier, where segmentation is legible
    static let donutLineWidth: CGFloat = 12
    static let pillCorner: CGFloat = 16
    static let panelCorner: CGFloat = 20
    static let panelWidth: CGFloat = 292

    // MARK: Colour

    /// Ring gradients. Two stops each: the leading colour is the "hot" end, so a nearly-full
    /// ring reads as warmer without needing a separate warning state.
    static func gradient(for provider: Provider, utilization: Double) -> AngularGradient {
        let stops: [Color]
        switch provider {
        case .claude: stops = [Color(red: 0.85, green: 0.40, blue: 0.25),
                               Color(red: 0.95, green: 0.55, blue: 0.30)]
        case .codex:  stops = [Color(red: 0.10, green: 0.72, blue: 0.52),
                               Color(red: 0.35, green: 0.85, blue: 0.60)]
        }
        // Over budget turns red regardless of provider — the one state that must not be
        // mistaken for brand colour.
        let over = [Color(red: 0.95, green: 0.26, blue: 0.21),
                    Color(red: 1.00, green: 0.45, blue: 0.35)]
        return AngularGradient(colors: utilization >= 1 ? over : stops,
                               center: .center,
                               angle: .degrees(-90))
    }

    static let trackColor = Color.primary.opacity(0.20)
    static let secondaryText = Color.secondary
}
