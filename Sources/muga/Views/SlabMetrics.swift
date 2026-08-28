import SwiftUI
import MugaKit

/// A burn sparkline: recent token spend per bucket, drawn as bars.
///
/// Tufte's sparkline brief is "a small, intense, word-sized graphic" — no axes, no gridlines,
/// no labels, read for shape rather than value. At 40x18pt that is all there is room for, and
/// shape is the useful part: it answers "am I burning harder than a moment ago" without a
/// number.
struct BurnSparkline: View {
    /// Oldest to newest.
    let samples: [Double]
    var tint: Color

    var body: some View {
        GeometryReader { geo in
            let peak = max(samples.max() ?? 1, 1)
            let count = max(samples.count, 1)
            let gap: CGFloat = 1.5
            let barWidth = max(1.5, (geo.size.width - gap * CGFloat(count - 1)) / CGFloat(count))

            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(samples.enumerated()), id: \.offset) { index, value in
                    let h = max(1.5, geo.size.height * (value / peak))
                    Capsule()
                        .fill(tint.opacity(index == samples.count - 1 ? 1 : 0.45))
                        .frame(width: barWidth, height: h)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
    }
}

/// A thin capsule meter with a label above it. Used for context-window pressure, where a full
/// ring would compete with the session ring for attention.
struct MiniMeter: View {
    let label: String
    let value: Double
    var tint: Color

    var body: some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.system(size: 8, weight: .medium))
                .kerning(0.3)
                .foregroundStyle(Theme.tertiaryText)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.ringTrack)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(2, geo.size.width * min(max(value, 0), 1)))
                }
            }
            .frame(height: 3)
        }
        .animation(Theme.ringValue, value: value)
    }
}

/// A compact figure with a caption beneath, for the secondary rows of the slab.
struct SlabStat: View {
    let value: String
    let caption: String
    var emphasis: Bool = false

    var body: some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: emphasis ? 12 : 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(caption)
                .font(.system(size: 8, weight: .medium))
                .kerning(0.3)
                .foregroundStyle(Theme.tertiaryText)
        }
    }
}

/// A hairline that separates blocks inside the slab without adding weight.
struct SlabRule: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(height: 0.75)
            .padding(.horizontal, 12)
    }
}
