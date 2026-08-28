import SwiftUI
import MugaKit

/// Per-model breakdown as a segmented donut.
///
/// Only ever rendered in the expanded tier at ~104pt. At collapsed sizes segmentation is
/// unreadable, so the pill uses separate rings instead — a rule taken from how Apple's Activity
/// rings handle multiple contributors.
struct SegmentedDonut: View {
    let shares: [FamilyShare]
    let provider: Provider
    var lineWidth: CGFloat = Theme.donutLineWidth

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var total: Int { max(shares.reduce(0) { $0 + $1.tokens.total }, 1) }

    /// Cumulative start/end fractions per segment, with a small gap so neighbouring arcs read
    /// as distinct without needing outlines.
    private var segments: [(share: FamilyShare, start: Double, end: Double)] {
        var out: [(FamilyShare, Double, Double)] = []
        var cursor = 0.0
        for s in shares {
            let fraction = Double(s.tokens.total) / Double(total)
            out.append((s, cursor, cursor + fraction))
            cursor += fraction
        }
        return out
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.trackColor, style: StrokeStyle(lineWidth: lineWidth))

            ForEach(segments, id: \.share.id) { seg in
                Circle()
                    .trim(from: seg.start, to: max(seg.start, seg.end - gap(for: seg)))
                    .stroke(Self.color(for: seg.share.family, provider: provider),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }

            // Hero value in the hole, where the eye already is.
            VStack(spacing: 0) {
                Text("\(shares.count)")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(shares.count == 1 ? "model" : "models")
                    .font(.system(size: 8))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(lineWidth / 2)
        .animation(reduceMotion ? .linear(duration: 0.12) : Theme.ringValue, value: total)
    }

    /// Segments below ~2% get no gap; carving a gap out of a sliver erases it entirely.
    private func gap(for seg: (share: FamilyShare, start: Double, end: Double)) -> Double {
        (seg.end - seg.start) > 0.02 ? 0.006 : 0
    }

    /// Family colours. Deliberately a fixed ramp per provider rather than random hues, so the
    /// same model keeps the same colour between launches.
    static func color(for family: String, provider: Provider) -> Color {
        switch family {
        case "Opus":   Color(red: 0.85, green: 0.40, blue: 0.25)
        case "Sonnet": Color(red: 0.95, green: 0.62, blue: 0.35)
        case "Haiku":  Color(red: 0.98, green: 0.80, blue: 0.50)
        case "Fable":  Color(red: 0.72, green: 0.45, blue: 0.85)
        case "Mythos": Color(red: 0.55, green: 0.40, blue: 0.90)
        case "Codex":  Color(red: 0.10, green: 0.72, blue: 0.52)
        case "GPT":    Color(red: 0.35, green: 0.85, blue: 0.60)
        default:       Color.gray
        }
    }
}
