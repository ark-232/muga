import SwiftUI
import MugaKit

/// What the overlay panel hosts: the slab moulded into a screen edge, with the callout floating
/// on its inward side.
///
/// Both children are positioned **explicitly** rather than laid out by a stack. An `HStack`
/// looks like the obvious choice and is wrong: the callout is taller than the slab, so the
/// stack's height changes when it appears, and a vertically-centred stack then shifts the slab
/// as a side effect — the slab visibly jumps every time the pointer arrives. Measuring the
/// slab's own rect and offsetting the callout against it keeps the slab perfectly still.
struct OverlayRootView: View {
    @Bindable var state: AppState
    /// Reports the slab's rect so AppKit can size the hover tracking area and hit region.
    var onSlabRect: (CGRect) -> Void = { _ in }

    /// Distance from the callout's top edge to its tail tip.
    private let tailInset: CGFloat = 34

    private var edge: SlabEdge { state.preferences.edge }

    /// Where the slab sits inside the panel.
    ///
    /// This is the alignment that was wrong: everything was pinned `.trailing` and vertically
    /// centred regardless of the chosen edge, so the left and beside-the-notch placements drew
    /// the slab in the wrong place entirely. Each edge needs its own anchor.
    private var slabAlignment: Alignment {
        switch edge {
        case .rightEdge:   .trailing
        case .leftEdge:    .leading
        case .besideNotch: .topTrailing
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            slab
            callout
        }
        .coordinateSpace(name: "root")
        .opacity(state.shouldShowSlab ? 1 : 0)
        .animation(Theme.collapse, value: state.shouldShowSlab)
    }

    private var slab: some View {
        SlabView(state: state, edge: edge)
            .background {
                GeometryReader { geo in
                    Color.clear.onChange(of: geo.frame(in: .named("root")), initial: true) { _, rect in
                        onSlabRect(rect)
                        MainActor.assumeIsolated { state.slabRect = rect }
                    }
                }
            }
            .onPreferenceChange(RingAnchorKey.self) { anchors in
                MainActor.assumeIsolated { state.ringAnchors = anchors }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: slabAlignment)
    }

    @ViewBuilder
    private var callout: some View {
        if let provider = state.calloutProvider, state.slabRect != .zero {
            let anchor = state.ringAnchors[provider] ?? Theme.slabTopPadding + Theme.ringOuter / 2
            let width = Theme.calloutWidth + Theme.calloutTailWidth
            // The bubble always opens toward the middle of the screen, so its tail points back
            // at the slab from whichever side the slab is on.
            let onLeftEdge = edge == .leftEdge
            let x = onLeftEdge
                ? state.slabRect.maxX + Theme.calloutGap
                : state.slabRect.minX - width - Theme.calloutGap

            CalloutView(provider: provider,
                        snapshot: state.snapshot(for: provider),
                        showDetail: state.detailProvider == provider,
                        tailY: tailInset,
                        tailOnLeading: onLeftEdge)
                .frame(width: width, alignment: .topLeading)
                .offset(x: x, y: max(0, state.slabRect.minY + anchor - tailInset))
                .transition(
                    .scale(scale: 0.9, anchor: onLeftEdge ? .leading : .trailing)
                    .combined(with: .opacity)
                    .combined(with: .offset(x: onLeftEdge ? -14 : 14))
                )
                // A hover peek must never intercept the pointer, or moving toward it would
                // read as leaving the slab and it would close under the cursor. A pinned
                // detail is the opposite: the user is going to move onto it to read it.
                .allowsHitTesting(state.detailProvider != nil)
        }
    }
}
