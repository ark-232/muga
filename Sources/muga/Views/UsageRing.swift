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
    var stroke: CGFloat = Theme.ringStroke
    var isActive: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var sweep: Double { min(max(utilization, 0), 1) }
    /// Colour comes from headroom, not from the provider — see Theme.headroomColor.
    private var color: Color { Theme.arc(for: provider, utilization: utilization) }
    private var faceSize: CGFloat { outer * (Theme.ringFace / Theme.ringOuter) }

    var body: some View {
        ZStack {
            // Estimated values get a DOTTED track. The dash period has to be coarse: at a
            // 34pt diameter a fine dash reads as gear teeth rather than as a signal.
            Circle()
                .stroke(Theme.ringTrack,
                        style: StrokeStyle(lineWidth: stroke, lineCap: .round,
                                           dash: confidence.isExact ? [] : [0.5, 6]))

            // The glow sits under the arc, not over it, so the stroke stays crisp.
            if !reduceTransparency {
                arcShape
                    .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .blur(radius: stroke * 1.1)
                    .opacity(0.85)
            }
            arcShape
                .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))

            Circle()
                .fill(Theme.ringFaceFill)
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

    private var utilization: Double { window?.utilization ?? 0 }
    private var confidence: Confidence { window?.confidence ?? .estimated }

    var body: some View {
        VStack(spacing: Theme.percentGap) {
            UsageRing(provider: provider,
                      utilization: utilization,
                      confidence: confidence,
                      isActive: isActive)
            Text(label)
                .font(.system(size: Theme.percentFont, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: utilization))
                .foregroundStyle(isActive ? Theme.primaryText : Theme.secondaryText)
        }
        .animation(Theme.counter, value: utilization)
    }

    private var label: String {
        guard window != nil else { return "--" }
        let pct = Int((utilization * 100).rounded())
        // The tilde is the text half of the estimated-vs-reported contract.
        return confidence.isExact ? "\(pct)%" : "~\(pct)%"
    }
}
