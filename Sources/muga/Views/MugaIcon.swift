import SwiftUI

/// The app icon, drawn entirely from shapes so it stays sharp at every size.
///
/// One motif: the edge slab, with a single gauge arc reading it. That is the product in one
/// picture — a boundary, and a measure against it — and it survives the test that matters,
/// which is whether it still reads at 32pt. Icons fail small when they carry two ideas; this
/// carries one, with the arc providing the only colour so the eye lands there first.
///
/// The container radius is 0.1811 of the canvas, the ratio Apple's own icon templates use
/// (185.4526 on a 1024 canvas), drawn with continuous curvature rather than a circular arc.
struct MugaIcon: View {
    var size: CGFloat = 128

    private var radius: CGFloat { size * 0.1811 }

    var body: some View {
        ZStack {
            // Ground: a top-lit near-black field, so the icon reads on a light Dock as well as
            // a dark one without needing a border.
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(white: 0.16), Color(white: 0.03)],
                    startPoint: .top, endPoint: .bottom))

            // A single implied light source from above, matching how the system lights its own
            // icons. Depth comes from this, not from stacked drop shadows.
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(
                    colors: [.white.opacity(0.13), .clear],
                    startPoint: .top, endPoint: .center))

            // The slab: the product's actual silhouette, bled off the trailing edge exactly as
            // it sits on a real screen.
            EdgeSlab(edgeRadius: size * 0.20, leadingRadius: size * 0.18, verticalRatio: 0.64)
                .fill(LinearGradient(
                    colors: [Color(white: 0.10), Color(white: 0.02)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size * 0.34, height: size * 0.62)
                .overlay {
                    EdgeSlab(edgeRadius: size * 0.20, leadingRadius: size * 0.18, verticalRatio: 0.64)
                        .stroke(.white.opacity(0.14), lineWidth: max(0.5, size * 0.005))
                        .frame(width: size * 0.34, height: size * 0.62)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, size * 0.06)

            // The gauge. Deliberately bleeding left of the slab so the composition is optically
            // balanced against the right-heavy silhouette rather than mathematically centred.
            Circle()
                .trim(from: 0, to: 0.68)
                .stroke(
                    AngularGradient(
                        colors: [Severity.color(0.15), Severity.color(0.55), Severity.color(0.95)],
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(155)),
                    style: StrokeStyle(lineWidth: size * 0.085, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: size * 0.46, height: size * 0.46)
                .offset(x: -size * 0.04, y: 0)
                .shadow(color: Severity.color(0.9).opacity(0.35), radius: size * 0.035)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
