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

    /// Union of the slab and, when a detail is pinned, the callout.
    ///
    /// AppKit hit-testing is driven by this rect. If it covers only the slab then the callout
    /// is transparent to the window server and a scroll wheel over it goes to whatever is
    /// behind, so a scrollable detail could never be scrolled at all.
    @State private var calloutRect: CGRect = .zero

    /// The rect last handed to AppKit, so tiny changes don't cause needless updates.
    @State private var publishedRegion: CGRect = .zero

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
            if state.isMinimized {
                sliver.transition(.opacity)
            } else {
                slab
                    // Content arrives after the container has settled rather than with it,
                    // which is what separates an expensive-feeling reveal from a cheap one.
                    .transition(.opacity.animation(Theme.contentReveal))
                callout
            }
        }
        .animation(state.isMinimized ? Theme.retract : Theme.reveal, value: state.isMinimized)
        .coordinateSpace(name: "root")
        .opacity(state.shouldShowSlab ? 1 : 0)
        .animation(Theme.collapse, value: state.shouldShowSlab)
    }

    /// Publishes the region AppKit should treat as interactive.
    private func publishInteractive() {
        let base = state.slabRect
        guard base != .zero else { return }
        var region = state.detailProvider != nil && calloutRect != .zero
            ? base.union(calloutRect)
            : base

        // Pad generously. The callout's measured frame shifts by a point or two as its content
        // scrolls, and re-publishing the hit region mid-gesture makes AppKit drop the scroll —
        // which showed up as being able to scroll down but never back up. Padding plus the
        // threshold below keeps the region stable for the whole gesture.
        region = region.insetBy(dx: -10, dy: -10)

        // Ignore sub-threshold churn so a scrolling callout cannot retrigger this.
        let moved = abs(region.minX - publishedRegion.minX) > 8
            || abs(region.minY - publishedRegion.minY) > 8
            || abs(region.width - publishedRegion.width) > 8
            || abs(region.height - publishedRegion.height) > 8
        guard moved else { return }

        publishedRegion = region
        onSlabRect(region)
    }

    /// The collapsed sliver: a thin bar carrying only the severity colour.
    ///
    /// Never zero-width. The genre keeps a permanently visible silhouette because a purely
    /// invisible hover target is undiscoverable — the user has no way to remember it is there.
    private var sliver: some View {
        let headline = state.orderedProviders.first.map { state.snapshot(for: $0) }
        let utilization = headline?.headlineWindow?.utilization ?? 0

        return EdgeSlab(edgeRadius: 12, leadingRadius: 10)
            .fill(Theme.slabFill)
            .overlay {
                Capsule()
                    .fill(Theme.headroomColor(utilization))
                    .frame(width: 2.5)
                    .padding(.vertical, 16)
                    .padding(.trailing, 3)
                    .opacity(headline?.isActive == true ? 0.95 : 0.4)
            }
            .scaleEffect(x: edge == .leftEdge ? -1 : 1, y: 1)
            .frame(width: Theme.sliverWidth, height: 86)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: slabAlignment)
    }

    private var slab: some View {
        SlabView(state: state, edge: edge)
            .background {
                GeometryReader { geo in
                    Color.clear.onChange(of: geo.frame(in: .named("root")), initial: true) { _, rect in
                        MainActor.assumeIsolated {
                            state.slabRect = rect
                            publishInteractive()
                        }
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
                .background {
                    GeometryReader { geo in
                        Color.clear.onChange(of: geo.frame(in: .named("root")), initial: true) { _, rect in
                            MainActor.assumeIsolated {
                                calloutRect = rect
                                publishInteractive()
                            }
                        }
                    }
                }
                .offset(x: x, y: max(0, state.slabRect.minY + anchor - tailInset))
                .transition(
                    .scale(scale: 0.9, anchor: onLeftEdge ? .leading : .trailing)
                    .combined(with: .opacity)
                    .combined(with: .offset(x: onLeftEdge ? -14 : 14))
                )
                // A hover peek must never intercept the pointer, or moving toward it would read
                // as leaving the slab and it would close under the cursor. A pinned detail is
                // the opposite: the user moves onto it to read and scroll it.
                .allowsHitTesting(state.detailProvider != nil)
                .onChange(of: state.detailProvider) { _, _ in publishInteractive() }
        }
    }
}
