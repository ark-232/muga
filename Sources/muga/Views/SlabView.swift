import SwiftUI
import MugaKit

/// Reports each ring's centre Y so the callout tail can point at the right one.
struct RingAnchorKey: PreferenceKey {
    static let defaultValue: [Provider: CGFloat] = [:]
    static func reduce(value: inout [Provider: CGFloat], nextValue: () -> [Provider: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The black slab flush to the screen edge, carrying one ring group per provider.
struct SlabView: View {
    let state: AppState
    /// Which side the slab is moulded into. The silhouette mirrors for the leading edge.
    var edge: SlabEdge = .rightEdge

    /// The flush side. For `.besideNotch` the slab still hangs off the right, under the menu bar.
    private var mirrored: Bool { edge == .leftEdge }

    var body: some View {
        VStack(spacing: Theme.groupSpacing) {
            ForEach(state.orderedProviders, id: \.self) { provider in
                let snap = state.snapshot(for: provider)
                RingGroup(provider: provider,
                          window: snap.headlineWindow,
                          isActive: snap.isActive)
                    .background {
                        // Publish this group's ring centre in the slab's coordinate space.
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: RingAnchorKey.self,
                                value: [provider: geo.frame(in: .named("slab")).minY
                                                  + Theme.ringOuter / 2])
                        }
                    }
                    // Neither hover nor tap is handled here. `.onHover` never fires while the
                    // app is inactive, which for an agent app is always, and a per-ring tap
                    // misses the slab's padding. Both are resolved from AppKit against the
                    // ring anchors this view publishes.
            }
        }
        .padding(.top, Theme.slabTopPadding)
        .padding(.bottom, Theme.slabBottomPadding)
        .frame(width: Theme.slabWidth)
        .background {
            EdgeSlab(edgeRadius: Theme.slabEdgeRadius,
                     leadingRadius: Theme.slabLeadingRadius)
                .fill(Theme.slabFill)
                // A left-edge slab is the same silhouette flipped, so the concave fillets meet
                // the left bezel and the shoulder faces inward.
                .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                // Layered shadows, tightest first: contact, then ambient, then a soft cast.
                // One large blur reads muddy; this is how the system separates the two lights.
                .shadow(color: .black.opacity(0.45), radius: 3,  x: mirrored ? 1 : -1,   y: 1)
                .shadow(color: .black.opacity(0.28), radius: 12, x: mirrored ? 5 : -5,   y: 6)
                .shadow(color: .black.opacity(0.14), radius: 30, x: mirrored ? 10 : -10, y: 14)
                .overlay {
                    // Specular rim along the leading edge, the way the physical bezel catches
                    // light. plusLighter keeps it from muddying the black.
                    EdgeSlab(edgeRadius: Theme.slabEdgeRadius,
                             leadingRadius: Theme.slabLeadingRadius)
                        .stroke(.white.opacity(0.10), lineWidth: 0.75)
                        .blendMode(.plusLighter)
                        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                }
        }
        .coordinateSpace(name: "slab")
    }
}
