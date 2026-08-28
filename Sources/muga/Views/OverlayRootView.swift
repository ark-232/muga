import SwiftUI
import MugaKit

/// What the overlay panel hosts: the slab pinned to the screen edge, with the callout floating
/// to its leading side.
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

    /// Distance from the callout's top edge to its tail tip. The tail is anchored near the top
    /// so the bubble hangs below the ring it describes.
    private let tailInset: CGFloat = 34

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
        SlabView(state: state)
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }

    @ViewBuilder
    private var callout: some View {
        if let provider = state.calloutProvider, state.slabRect != .zero {
            let anchor = state.ringAnchors[provider] ?? Theme.slabTopPadding + Theme.ringOuter / 2
            let width = Theme.calloutWidth + Theme.calloutTailWidth

            CalloutView(provider: provider,
                        snapshot: state.snapshot(for: provider),
                        showDetail: state.detailProvider == provider,
                        tailY: tailInset)
                .frame(width: width, alignment: .topLeading)
                .offset(x: state.slabRect.minX - width - Theme.calloutGap,
                        y: max(0, state.slabRect.minY + anchor - tailInset))
                // Grows out of the ring it belongs to, not from its own centre.
                .transition(
                    .scale(scale: 0.9, anchor: .trailing)
                    .combined(with: .opacity)
                    .combined(with: .offset(x: 14))
                )
                // Never intercepts the pointer: moving onto the callout must not read as
                // leaving the slab, and clicks belong to whatever is underneath.
                .allowsHitTesting(false)
        }
    }
}
