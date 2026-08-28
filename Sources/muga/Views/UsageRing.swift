import SwiftUI
import MugaKit

/// The signature element: a circular usage gauge.
///
/// Rendering notes, all deliberate:
/// - `.trim` + `AngularGradient` + `.round` caps is still the canonical SwiftUI ring; no newer
///   Shape API supersedes it on macOS 26.
/// - Rotated -90 degrees so zero sits at twelve o'clock.
/// - Padding equals half the line width, or the stroke clips against the frame.
/// - An **estimated** value draws a dashed track. This is the visual contract that stops a
///   locally-inferred percentage from masquerading as a server-reported one.
/// - Past ~95% a leading cap dot with its own shadow appears, reproducing the Apple Watch
///   closed-ring cue and giving over-budget an unmistakable read.
struct UsageRing: View {
    let provider: Provider
    let utilization: Double
    let confidence: Confidence
    var size: CGFloat = Theme.ringSize
    var lineWidth: CGFloat = Theme.ringLineWidth
    /// Drives the idle dimming; a provider with nothing happening should not draw the eye.
    var isActive: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// The visible sweep. Clamped to one full lap: past 100% the overflow is communicated by
    /// the cap and colour, not by winding the stroke around again (which reads as a lower value).
    private var sweep: Double { min(max(utilization, 0), 1) }
    private var isOverflowing: Bool { utilization >= 0.95 }

    private var capAngle: Angle { .degrees(sweep * 360 - 90) }

    var body: some View {
        ZStack {
            track
            arc
            glyph
            if isOverflowing { leadingCap }
        }
        .frame(width: size, height: size)
        .padding(lineWidth / 2)
        .opacity(isActive ? 1 : 0.38)
        .animation(reduceMotion ? .linear(duration: 0.12) : Theme.ringValue, value: utilization)
        .animation(Theme.peek, value: isActive)
        .accessibilityElement()
        .accessibilityLabel("\(provider.displayName) usage")
        .accessibilityValue(accessibilityText)
    }

    /// The provider mark, sized off the ring so it stays optically centred at any scale.
    private var glyph: some View {
        Image(systemName: provider.symbolName)
            .font(.system(size: size * 0.40, weight: .medium))
            .foregroundStyle(isActive ? Color.primary.opacity(0.92) : Color.primary.opacity(0.45))
            // Fires only when a threshold is genuinely crossed, never on routine updates.
            .symbolEffect(.bounce, options: .nonRepeating, value: isOverflowing)
    }

    private var track: some View {
        Circle()
            .stroke(
                Theme.trackColor,
                style: StrokeStyle(
                    lineWidth: lineWidth,
                    lineCap: .round,
                    // Dashes mark an inferred number. Deliberately visible at a glance.
                    dash: confidence.isExact ? [] : [1.5, 3]
                )
            )
    }

    private var arc: some View {
        Circle()
            .trim(from: 0, to: sweep)
            .stroke(
                Theme.gradient(for: provider, utilization: utilization),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            )
            .rotationEffect(.degrees(-90))
            // A soft duplicate underneath is how Apple's own samples glow; cheaper and better
            // behaved than a shader at this size.
            .background(
                Circle()
                    .trim(from: 0, to: sweep)
                    .stroke(Theme.gradient(for: provider, utilization: utilization),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .blur(radius: reduceTransparency ? 0 : lineWidth * 0.9)
                    .opacity(reduceTransparency ? 0 : 0.55)
            )
    }

    /// The dot that sits at the head of the arc once it nears a full lap, with a shadow that
    /// implies the stroke has lapped over its own tail.
    private var leadingCap: some View {
        Circle()
            .fill(Theme.gradient(for: provider, utilization: utilization))
            .frame(width: lineWidth, height: lineWidth)
            .shadow(color: .black.opacity(0.45), radius: lineWidth * 0.5, x: 0, y: 0)
            .offset(y: -(size / 2))
            .rotationEffect(capAngle + .degrees(90))
    }

    private var accessibilityText: String {
        let pct = Int((utilization * 100).rounded())
        return confidence.isExact ? "\(pct) percent" : "about \(pct) percent, estimated"
    }
}

/// Ring plus its percentage, the unit that repeats down the collapsed pill.
struct RingStack: View {
    let provider: Provider
    let window: UsageWindow?
    let isActive: Bool

    private var utilization: Double { window?.utilization ?? 0 }
    private var confidence: Confidence { window?.confidence ?? .estimated }

    var body: some View {
        VStack(spacing: 3) {
            UsageRing(provider: provider,
                      utilization: utilization,
                      confidence: confidence,
                      isActive: isActive)
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: utilization))
                .foregroundStyle(isActive ? Theme.secondaryText : Theme.secondaryText.opacity(0.5))
        }
        .animation(Theme.counter, value: utilization)
    }

    private var label: String {
        guard window != nil else { return "--" }
        let pct = Int((utilization * 100).rounded())
        // A leading tilde is the text half of the estimated-vs-reported contract.
        return confidence.isExact ? "\(pct)%" : "~\(pct)%"
    }
}
