import SwiftUI
import MugaKit

/// What the panel actually hosts: pill and expanded panel, anchored top-trailing so both grow
/// away from the notch rather than drifting.
struct NotchRootView: View {
    @Bindable var state: AppState
    /// Reports the visible content rect back to AppKit so the hover tracking area matches the
    /// pill, not the whole (mostly empty) panel.
    var onContentRect: (CGRect) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            content
                .background {
                    GeometryReader { geo in
                        Color.clear.onChange(of: geo.frame(in: .global), initial: true) { _, rect in
                            onContentRect(rect)
                        }
                    }
                }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.top, 6)
        .padding(.trailing, 10)
    }

    @ViewBuilder
    private var content: some View {
        if state.isExpanded {
            ExpandedPanel(state: state)
                // Grows from its top-trailing corner, which is where the pill was — the
                // transform origin rule. Never a centre scale.
                .transition(
                    .scale(scale: 0.86, anchor: .topTrailing)
                    .combined(with: .opacity)
                )
        } else {
            PillView(state: state)
                .scaleEffect(state.isHovering ? 1.06 : 1.0, anchor: .topTrailing)
                .transition(
                    .scale(scale: 0.9, anchor: .topTrailing)
                    .combined(with: .opacity)
                )
                .onTapGesture {
                    withAnimation(motion(Theme.expand)) { state.isExpanded = true }
                }
        }
    }

    private func motion(_ animation: Animation) -> Animation {
        reduceMotion ? .linear(duration: 0.12) : animation
    }
}
