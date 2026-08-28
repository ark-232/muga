import SwiftUI
import MugaKit

/// Reports each ring's centre Y so the callout tail can point at the right one.
struct RingAnchorKey: PreferenceKey {
    static let defaultValue: [Provider: CGFloat] = [:]
    static func reduce(value: inout [Provider: CGFloat], nextValue: () -> [Provider: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The slab: one block per provider, moulded into the screen edge.
///
/// # Information hierarchy
///
/// Ranked by the decision each figure supports, not by how interesting it is:
///
/// 1. **Session limit** — "can I keep working right now?" The ring, always, in a fixed position.
/// 2. **Context window** — "do I need to compact before this turn?" A linear meter rather than a
///    second ring, because a second ring would compete with the first for the same visual
///    grammar and a 1-D bar is read faster anyway.
/// 3. **Model and effort** — "am I accidentally burning Opus at max effort?"
/// 4. **Weekly limit** — real, but rarely the thing that stops you in the next ten minutes, so
///    it gets a hairline rather than a meter.
/// 5. **Burn trend** — a sparkline, shown only when there is vertical room.
/// 6. **Time to reset.**
///
/// Everything else — cache rates, subagent and skill spend, tool errors, branch attribution —
/// is richer but answers *why*, not *what do I do next*, so it lives in the callout.
struct SlabView: View {
    let state: AppState
    var edge: SlabEdge = .rightEdge

    private var mirrored: Bool { edge == .leftEdge }
    private var providers: [Provider] { state.orderedProviders }
    /// With a single provider there is room for the full stack; with two, each block compresses.
    private var solo: Bool { providers.count <= 1 }

    var body: some View {
        VStack(spacing: solo ? 14 : Theme.groupSpacing) {
            ForEach(Array(providers.enumerated()), id: \.element) { index, provider in
                if index > 0 { SlabRule() }
                block(for: provider)
            }
        }
        .padding(.top, Theme.slabTopPadding)
        .padding(.bottom, Theme.slabBottomPadding)
        .frame(width: Theme.slabWidth)
        .background {
            EdgeSlab(edgeRadius: Theme.slabEdgeRadius,
                     leadingRadius: Theme.slabLeadingRadius)
                .fill(Theme.slabFill)
                .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                // A tight contact shadow only.
                //
                // The previous version stacked a 30pt-radius ambient shadow on top of this, and
                // on a dark desktop that reads as a grey rectangular haze around the slab
                // rather than as depth — a large soft shadow behind a near-black object has
                // nothing to darken, so all it does is fog the wallpaper. The rim highlight
                // below does the lifting instead.
                .shadow(color: .black.opacity(0.55), radius: 4, x: mirrored ? 2 : -2, y: 1)
                .overlay {
                    EdgeSlab(edgeRadius: Theme.slabEdgeRadius,
                             leadingRadius: Theme.slabLeadingRadius)
                        .stroke(Theme.hairline, lineWidth: 0.75)
                        .blendMode(.plusLighter)
                        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                }
        }
        .coordinateSpace(name: "slab")
    }

    @ViewBuilder
    private func block(for provider: Provider) -> some View {
        let snap = state.snapshot(for: provider)
        let insights = snap.insights

        VStack(spacing: solo ? 12 : 6) {
            // 1. Primary: the session ring.
            RingGroup(provider: provider,
                      window: snap.headlineWindow,
                      isActive: snap.isActive,
                      compact: !solo)
                .background {
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: RingAnchorKey.self,
                            value: [provider: geo.frame(in: .named("slab")).minY
                                              + (solo ? Theme.ringOuter : Theme.ringOuter * 0.8) / 2])
                    }
                }

            // 2. Secondary: context-window pressure, as a bar rather than a competing ring.
            if let ctx = insights.contextUsedPercent {
                MiniMeter(label: "CTX", value: ctx, tint: Theme.headroomColor(ctx))
                    .frame(width: 40)
            }

            if solo {
                // 3. Model and effort.
                if let model = snap.models.first {
                    SlabStat(value: model.family.prefix(3).uppercased(),
                             caption: effortCaption(snap))
                }

                // 4. Weekly: a hairline, not a meter — it rarely decides the next ten minutes.
                if let weekly = snap.window(.weekly) {
                    weeklyLine(weekly)
                }

                // 5. Burn trend.
                if insights.burnSeries.contains(where: { $0 > 0 }) {
                    BurnSparkline(samples: insights.burnSeries,
                                  tint: Theme.headroomColor(snap.headlineWindow?.utilization ?? 0))
                        .frame(width: 40, height: 15)
                }

                // 6. Cost this window, and when it resets.
                if insights.sessionCostUSD > 0 {
                    SlabStat(value: Insights.Format.money(insights.sessionCostUSD),
                             caption: "SESSION")
                }
                if let reset = snap.headlineWindow?.resetsAt {
                    Text(countdown(to: reset))
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
        }
    }

    private func weeklyLine(_ window: UsageWindow) -> some View {
        VStack(spacing: 2) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.ringTrack.opacity(0.6))
                    Capsule()
                        .fill(Theme.headroomColor(window.utilization).opacity(0.75))
                        .frame(width: max(2, geo.size.width * min(window.utilization, 1)))
                }
            }
            .frame(width: 40, height: 2.5)
            Text("WEEK \(window.percent)%")
                .font(.system(size: 7.5, weight: .medium))
                .kerning(0.3)
                .foregroundStyle(Theme.tertiaryText)
        }
    }

    private func effortCaption(_ snap: UsageSnapshot) -> String {
        snap.isActive ? "ACTIVE" : "IDLE"
    }

    /// Time remaining, in the shortest form that is still unambiguous.
    private func countdown(to date: Date) -> String {
        let remaining = date.timeIntervalSinceNow
        guard remaining > 0 else { return "now" }
        let hours = Int(remaining) / 3600
        let minutes = (Int(remaining) % 3600) / 60
        return hours > 0 ? "\(hours)h\(String(format: "%02d", minutes))" : "\(minutes)m"
    }
}
