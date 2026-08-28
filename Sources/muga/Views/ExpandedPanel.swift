import SwiftUI
import MugaKit

/// The click-to-expand tier: windows, per-model split, token detail.
///
/// Hard size ceiling by design. When there is more to say than fits here it belongs in a
/// separate window, not in a taller notch panel.
struct ExpandedPanel: View {
    let state: AppState
    @State private var selected: Provider = .claude

    private var snapshot: UsageSnapshot { state.snapshot(for: selected) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            windows
            if !snapshot.models.isEmpty {
                Divider().opacity(0.5)
                modelBreakdown
                Divider().opacity(0.5)
                tokenDetail
            }
        }
        .padding(14)
        .frame(width: Theme.panelWidth, alignment: .leading)
        .background {
            ZStack {
                Surface.panel
                RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 0.5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
        .shadow(color: .black.opacity(0.6), radius: 22, y: 8)
        .geometryGroup()
    }

    private var header: some View {
        HStack(spacing: 8) {
            UsageRing(provider: selected,
                      utilization: snapshot.headlineWindow?.utilization ?? 0,
                      confidence: snapshot.headlineWindow?.confidence ?? .estimated,
                      size: 16, lineWidth: 2.5,
                      isActive: snapshot.isActive)
            Text("\(selected.displayName) Usage")
                .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 4)
            if state.visibleProviders.count > 1 {
                ForEach(state.visibleProviders, id: \.self) { p in
                    Button {
                        withAnimation(Theme.peek) { selected = p }
                    } label: {
                        Circle()
                            .fill(p == selected ? Color.primary : Theme.trackColor)
                            .frame(width: 5, height: 5)
                    }
                    .buttonStyle(.plain)
                    .help(p.displayName)
                }
            }
        }
    }

    private var windows: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(snapshot.windows, id: \.kind) { w in
                WindowBar(window: w, provider: selected)
            }
            if snapshot.windows.contains(where: { !$0.confidence.isExact }) {
                Text("Estimated from local usage. Anthropic does not publish plan ceilings.")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.secondaryText.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Segmentation is legible here because the donut is 104pt. It would not be at 26pt, which
    /// is why the collapsed tier uses separate rings instead.
    private var modelBreakdown: some View {
        HStack(alignment: .center, spacing: 14) {
            SegmentedDonut(shares: snapshot.familyBreakdown, provider: selected)
                .frame(width: Theme.donutSize, height: Theme.donutSize)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(snapshot.familyBreakdown.prefix(4)) { share in
                    let pct = snapshot.totalTokens.total > 0
                        ? Double(share.tokens.total) / Double(snapshot.totalTokens.total) * 100
                        : 0
                    HStack(spacing: 6) {
                        Circle()
                            .fill(SegmentedDonut.color(for: share.family, provider: selected))
                            .frame(width: 6, height: 6)
                        Text(share.family)
                            .font(.system(size: 10, weight: .medium))
                        Spacer(minLength: 4)
                        Text("\(Int(pct))%")
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
    }

    private var tokenDetail: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Hero number first, supporting rows beneath.
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Format.tokens(snapshot.totalTokens.total))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(snapshot.totalTokens.total)))
                Text("tokens")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 4)
                Text(Format.money(snapshot.totalCostUSD))
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: snapshot.totalCostUSD))
            }

            StatRow(label: "In (incl. cache)", value: Format.tokens(snapshot.totalTokens.inputTraffic))
            StatRow(label: "Out", value: Format.tokens(snapshot.totalTokens.output))
            if snapshot.totalTokens.thinking > 0 {
                StatRow(label: "  of which thinking", value: Format.tokens(snapshot.totalTokens.thinking))
            }
            StatRow(label: "Cache read", value: Format.tokens(snapshot.totalTokens.cacheRead))
            StatRow(label: "Cache write", value: Format.tokens(snapshot.totalTokens.cacheCreation))
            StatRow(label: "Cache hit rate",
                    value: Format.percent(snapshot.totalTokens.cacheHitRate),
                    emphasis: true)
            if snapshot.subagentTokens.total > 0 {
                let share = Double(snapshot.subagentTokens.total) / Double(max(snapshot.totalTokens.total, 1))
                StatRow(label: "Subagents", value: "\(Format.tokens(snapshot.subagentTokens.total))  (\(Format.percent(share)))")
            }
        }
        .animation(Theme.counter, value: snapshot.totalTokens.total)
    }
}

/// Number formatting rules, kept in one place because the design contract is specific:
/// abbreviate only above ~1M, group with separators below that, always tabular.
enum Format {
    static func tokens(_ n: Int) -> String {
        if n >= 1_000_000 {
            return String(format: "%.1fM", Double(n) / 1_000_000)
        }
        return n.formatted(.number.grouping(.automatic))
    }

    static func money(_ usd: Double) -> String {
        usd >= 100 ? String(format: "$%.0f", usd) : String(format: "$%.2f", usd)
    }

    static func percent(_ fraction: Double) -> String {
        String(format: "%.0f%%", fraction * 100)
    }
}
