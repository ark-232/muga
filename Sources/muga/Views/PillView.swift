import SwiftUI
import MugaKit

/// The collapsed pill: one ring per provider, hanging beside the notch.
///
/// Small multiples, not one segmented ring. Segment boundaries stop being legible below roughly
/// 40pt and the rings here are 26pt; Apple's own Move ring sums its sources and laps rather than
/// splitting into arcs, for exactly this reason.
struct PillView: View {
    let state: AppState

    var body: some View {
        VStack(spacing: 10) {
            ForEach(state.visibleProviders, id: \.self) { provider in
                let snap = state.snapshot(for: provider)
                RingStack(provider: provider,
                          window: snap.headlineWindow,
                          isActive: snap.isActive)
            }
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 9)
        .background {
            // Glass belongs to chrome, not content: the shell gets it, the rings inside do not.
            //
            // The fill is near-black rather than a material because this pill reads as an
            // extension of the notch hardware, and the notch is black on every Mac. The hairline
            // and shadow are what keep it legible against a dark window underneath — without
            // them the whole surface disappears on a black terminal.
            ZStack {
                Surface.pill
                RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 0.5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous))
        .shadow(color: .black.opacity(0.55), radius: 12, y: 4)
        // Keeps the pill rigid while it scales, instead of letting children re-interpret the
        // animation and shear apart.
        .geometryGroup()
    }
}

/// Rows of "label left, tabular number right" — the pattern iStat Menus, Screen Time and
/// Flighty all converge on. No gridlines, no chrome, one hero value above.
struct StatRow: View {
    let label: String
    let value: String
    var emphasis: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 11, weight: emphasis ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(emphasis ? .primary : Theme.secondaryText)
        }
    }
}

/// A window's progress bar with its reset time — the "Current session / resets in 51 min" unit.
struct WindowBar: View {
    let window: UsageWindow
    let provider: Provider

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(window.kind.label)
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 8)
                Text(resetText)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.secondaryText)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.trackColor)
                    Capsule()
                        .fill(Theme.gradient(for: provider, utilization: window.utilization))
                        .frame(width: max(3, geo.size.width * min(window.utilization, 1)))
                }
            }
            .frame(height: 4)

            HStack(spacing: 3) {
                Text(percentText)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: window.utilization))
                Text("used")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .animation(Theme.ringValue, value: window.utilization)
    }

    private var percentText: String {
        window.confidence.isExact ? "\(window.percent)%" : "~\(window.percent)%"
    }

    private var resetText: String {
        guard let reset = window.resetsAt else { return "" }
        let remaining = reset.timeIntervalSinceNow
        guard remaining > 0 else { return "resetting" }
        if remaining < 3600 {
            return "resets in \(Int(remaining / 60)) min"
        }
        if remaining < 24 * 3600 {
            return "resets in \(Int(remaining / 3600))h"
        }
        return "resets \(reset.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"
    }
}
