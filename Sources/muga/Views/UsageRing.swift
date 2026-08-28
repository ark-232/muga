import SwiftUI
import MugaKit

/// A provider badge: coloured arc around a dark face carrying the mark.
///
/// Layer order matters and differs from the first version, which drew the mark and the arc at
/// the same radius and looked flat. Here:
///   1. grey track, a full circle
///   2. the coloured arc on top of it, round caps, from 12 o'clock clockwise
///   3. a darker face disc inset inside the track
///   4. the mark, centred on the face
///
/// An **estimated** value draws a dashed track. That is the visual half of the contract that
/// stops a locally-inferred percentage passing as a server-reported one.
struct UsageRing: View {
    let provider: Provider
    let utilization: Double
    let confidence: Confidence
    var outer: CGFloat = Theme.ringOuter
    var stroke: CGFloat? = nil
    var isActive: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var sweep: Double { min(max(utilization, 0), 1) }
    /// Thickens near the limit so severity survives colour blindness and greyscale.
    private var lineWidth: CGFloat { stroke ?? Theme.strokeWidth(for: utilization) }
    /// Colour comes from headroom, not from the provider — see Theme.headroomColor.
    private var color: Color { Theme.arc(for: provider, utilization: utilization) }
    private var faceSize: CGFloat { outer * (Theme.ringFace / Theme.ringOuter) }

    var body: some View {
        ZStack {
            // Estimated values get a DOTTED track. The dash period has to be coarse: at a
            // 34pt diameter a fine dash reads as gear teeth rather than as a signal.
            Circle()
                .stroke(Theme.ringTrack,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round,
                                           dash: confidence.isExact ? [] : [0.5, 6]))

            // Glow, under the arc so the stroke stays crisp.
            //
            // Blur is held at or below the stroke width: a wide diffuse blur reads as a shadow
            // bolted on, a tight one reads as light coming off the stroke. It is also gated on
            // severity rather than drawn always — if every badge glows, nothing reads as hot.
            if !reduceTransparency, utilization >= 0.75 {
                arcShape
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .blur(radius: lineWidth * 0.75)
                    .opacity(0.30 + 0.25 * min(1, (utilization - 0.75) / 0.25))
            }
            arcShape
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))

            Circle()
                .fill(Theme.ringFaceFill)
                .frame(width: faceSize, height: faceSize)

            // Provider identity lives here, not in the arc.
            //
            // Because the arc now encodes headroom, the mark is the only thing left telling
            // three same-sized badges apart. A thin brand-tinted hairline around the face gives
            // recognition a second cue without competing with the severity signal.
            Circle()
                .strokeBorder(Theme.arcColor(for: provider).opacity(0.55), lineWidth: 1)
                .frame(width: faceSize, height: faceSize)

            ProviderMark(provider: provider, size: outer * (Theme.markSize / Theme.ringOuter))
                .foregroundStyle(Theme.primaryText)
        }
        .frame(width: outer, height: outer)
        .opacity(isActive ? 1 : 0.42)
        .animation(reduceMotion ? .linear(duration: 0.12) : Theme.ringValue, value: utilization)
        .animation(Theme.peek, value: isActive)
        .accessibilityElement()
        .accessibilityLabel("\(provider.displayName) usage")
        .accessibilityValue(confidence.isExact
                            ? "\(Int(utilization * 100)) percent"
                            : "about \(Int(utilization * 100)) percent, estimated")
    }

    private var arcShape: some Shape {
        Circle().trim(from: 0, to: sweep).rotation(.degrees(-90))
    }
}

/// Ring plus the percentage beneath it — the unit that repeats down the slab.
struct RingGroup: View {
    let provider: Provider
    let window: UsageWindow?
    let isActive: Bool
    /// Two providers share the column, so each ring gives up some size.
    var compact: Bool = false

    private var outer: CGFloat { compact ? Theme.ringOuter * 0.8 : Theme.ringOuter }

    private var utilization: Double { window?.utilization ?? 0 }
    private var confidence: Confidence { window?.confidence ?? .relative }

    var body: some View {
        VStack(spacing: Theme.percentGap) {
            UsageRing(provider: provider,
                      utilization: utilization,
                      confidence: confidence,
                      outer: outer,
                      isActive: isActive)
            // SF Pro, not Rounded: rounded terminals cost the stroke contrast that separates
            // 3/8/6/9 at 13pt, which is the opposite of what a glanceable readout needs.
            // Weight is the third severity channel.
            Text(label)
                .font(.system(size: compact ? Theme.percentFont - 1 : Theme.percentFont,
                              weight: Theme.percentWeight(for: utilization)))
                .monospacedDigit()
                .contentTransition(.numericText(value: utilization))
                .foregroundStyle(numeralColor)
        }
        .animation(Theme.counter, value: utilization)
    }

    private var label: String {
        guard window != nil else { return "--" }
        return "\(Int((utilization * 100).rounded()))%"
    }

    /// Estimated values are dimmed rather than prefixed.
    ///
    /// A tilde is one glyph wide, easy to lose beside a percent sign at 13pt, and reads as a
    /// minus sign to some eyes. Instrumentation UIs mark derived values typographically
    /// instead: full-strength for measured, secondary for inferred. The dotted ring track
    /// carries the same distinction at a glance.
    private var numeralColor: Color {
        guard isActive else { return Theme.secondaryText }
        return confidence.isExact ? Theme.primaryText : Theme.primaryText.opacity(0.62)
    }
}
