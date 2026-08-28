import SwiftUI
import MugaKit

/// The popover: a black bubble with a tail pointing at the ring it describes.
///
/// Two tiers live here. Hovering a ring shows its limit windows; clicking opens the detail
/// section beneath with the per-model split and token counts. Anything richer than this belongs
/// in a real window rather than a taller bubble.
struct CalloutView: View {
    let provider: Provider
    let snapshot: UsageSnapshot
    let showDetail: Bool
    /// Tail target, in this view's own coordinates.
    let tailY: CGFloat
    /// Tail points left, for a slab on the left screen edge.
    var tailOnLeading: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            ForEach(snapshot.windows, id: \.kind) { w in
                WindowRow(window: w, provider: provider)
            }
            if snapshot.windows.contains(where: { !$0.confidence.isExact }) {
                Text("Estimated from local usage. Plan ceilings are not published.")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.secondaryText.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showDetail { detail }
        }
        // Generous headroom above the mark. At 14pt the header crowded the bubble's top edge;
        // the reference leaves noticeably more air above the title than below it.
        .padding(.top, 22)
        .padding(.bottom, 14)
        .padding(.leading, tailOnLeading ? Theme.calloutTailWidth + 14 : 14)
        .padding(.trailing, tailOnLeading ? 14 : Theme.calloutTailWidth + 14)
        .frame(width: Theme.calloutWidth + Theme.calloutTailWidth, alignment: .leading)
        .background {
            CalloutBubble(cornerRadius: Theme.calloutCorner,
                          tailWidth: Theme.calloutTailWidth,
                          tailY: tailY,
                          onLeading: tailOnLeading)
                .fill(Theme.calloutFill)
                .shadow(color: .black.opacity(0.5),  radius: 4,  y: 2)
                .shadow(color: .black.opacity(0.32), radius: 18, y: 10)
        }
        .geometryGroup()
    }

    private var header: some View {
        HStack(spacing: 7) {
            ProviderMark(provider: provider, size: 13)
                .foregroundStyle(Theme.primaryText)
            Text("\(provider.displayName) Usage")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
        }
    }

    @ViewBuilder
    private var detail: some View {
        Divider().overlay(Color.white.opacity(0.10))

        let t = snapshot.totalTokens
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Format.tokens(t.total))
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(t.total)))
                    .foregroundStyle(Theme.primaryText)
                Text("tokens")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 4)
                Text(Format.money(snapshot.totalCostUSD))
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.primaryText)
            }

            StatRow(label: "In (incl. cache)", value: Format.tokens(t.inputTraffic))
            StatRow(label: "Out", value: Format.tokens(t.output))
            if t.thinking > 0 {
                StatRow(label: "of which thinking", value: Format.tokens(t.thinking), indented: true)
            }
            StatRow(label: "Cache hit rate", value: Format.percent(t.cacheHitRate), emphasis: true)
            if snapshot.subagentTokens.total > 0 {
                let share = Double(snapshot.subagentTokens.total) / Double(max(t.total, 1))
                StatRow(label: "Subagents",
                        value: "\(Format.tokens(snapshot.subagentTokens.total)) (\(Format.percent(share)))")
            }

            if !snapshot.familyBreakdown.isEmpty {
                Divider().overlay(Color.white.opacity(0.10)).padding(.vertical, 2)
                ForEach(snapshot.familyBreakdown.prefix(4)) { share in
                    let pct = t.total > 0 ? Double(share.tokens.total) / Double(t.total) : 0
                    ModelRow(family: share.family, share: pct, provider: provider)
                }
            }

            insights

            // Costs are API-equivalent, not what a subscription is billed. Users punish a
            // tracker hard for a confident wrong number, so the caveat is stated, not implied.
            Text("Costs are API-equivalent estimates, not your actual bill.")
                .font(.system(size: 9))
                .foregroundStyle(Theme.secondaryText.opacity(0.75))
                .padding(.top, 2)
        }
        .animation(Theme.counter, value: t.total)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

extension CalloutView {
    /// The analysis layer, which is the part no other tracker shows.
    @ViewBuilder
    var insights: some View {
        let i = snapshot.insights

        if !i.byAgent.isEmpty {
            Divider().overlay(Color.white.opacity(0.10)).padding(.vertical, 2)
            SectionLabel("Subagents")
            ForEach(i.byAgent.prefix(4)) { agent in
                StatRow(label: agent.name,
                        value: "\(Insights.Format.money(agent.costUSD))  ·  \(agent.turns)")
            }
        }

        if !i.bySkill.isEmpty {
            SectionLabel("Skills").padding(.top, 4)
            ForEach(i.bySkill.prefix(3)) { skill in
                StatRow(label: skill.name, value: Insights.Format.money(skill.costUSD))
            }
        }

        let noisy = i.tools.filter { $0.errors > 0 }.prefix(3)
        if !noisy.isEmpty {
            SectionLabel("Tool failures").padding(.top, 4)
            ForEach(Array(noisy)) { tool in
                StatRow(label: tool.name,
                        value: "\(tool.errors)/\(tool.calls)  ·  \(Insights.Format.percent(tool.errorRate))",
                        emphasis: tool.errorRate > 0.15)
            }
        }

        if i.rateLimited > 0 || i.webSearches + i.webFetches > 0 {
            SectionLabel("Other").padding(.top, 4)
            if i.rateLimited > 0 {
                StatRow(label: "Rate-limited", value: "\(i.rateLimited)x", emphasis: true)
            }
            if i.webSearches + i.webFetches > 0 {
                StatRow(label: "Web calls (billed separately)",
                        value: "\(i.webSearches + i.webFetches)")
            }
        }
    }
}

/// Small uppercase divider label inside the callout.
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .semibold))
            .kerning(0.5)
            .foregroundStyle(Theme.secondaryText.opacity(0.8))
    }
}

/// One limit window: label, reset time, bar, percentage beneath — the reference layout.
struct WindowRow: View {
    let window: UsageWindow
    let provider: Provider

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(window.kind.label)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.primaryText)
                Spacer(minLength: 8)
                Text(resetText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.secondaryText)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.barTrack)
                    Capsule()
                        .fill(Theme.arc(for: provider, utilization: window.utilization))
                        .frame(width: max(4, geo.size.width * min(window.utilization, 1)))
                }
            }
            .frame(height: 5)
            Text("\(percentText) Used")
                .font(.system(size: 10.5))
                .monospacedDigit()
                .contentTransition(.numericText(value: window.utilization))
                .foregroundStyle(Theme.secondaryText)
        }
        .animation(Theme.ringValue, value: window.utilization)
    }

    private var percentText: String {
        window.confidence.isExact ? "\(window.percent)%" : "~\(window.percent)%"
    }

    private var resetText: String {
        guard let reset = window.resetsAt else { return "" }
        let remaining = reset.timeIntervalSinceNow
        guard remaining > 0 else { return "Resetting" }
        if remaining < 3600 { return "Resets in \(Int(remaining / 60)) min" }
        if remaining < 24 * 3600 { return "Resets in \(Int(remaining / 3600))h" }
        return "Resets \(reset.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"
    }
}

struct StatRow: View {
    let label: String
    let value: String
    var emphasis: Bool = false
    var indented: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .padding(.leading, indented ? 10 : 0)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 11, weight: emphasis ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(emphasis ? Theme.primaryText : Theme.secondaryText)
        }
    }
}

struct ModelRow: View {
    let family: String
    let share: Double
    let provider: Provider

    var body: some View {
        HStack(spacing: 7) {
            Capsule()
                .fill(Theme.arcColor(for: provider).opacity(0.35 + 0.65 * share))
                .frame(width: 3, height: 11)
            Text(family)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.primaryText)
            Spacer(minLength: 6)
            Text(Format.percent(share))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Theme.secondaryText)
        }
    }
}

/// Number formatting: abbreviate only above ~1M, group below that, always tabular.
enum Format {
    static func tokens(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1_000_000)
                       : n.formatted(.number.grouping(.automatic))
    }
    static func money(_ usd: Double) -> String {
        usd >= 100 ? String(format: "$%.0f", usd) : String(format: "$%.2f", usd)
    }
    static func percent(_ fraction: Double) -> String {
        String(format: "%.0f%%", fraction * 100)
    }
}
