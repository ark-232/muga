import SwiftUI

/// The slab silhouette: flush to the trailing screen edge, with an S-curve at each end.
///
/// This shape is the whole illusion. A plain rounded rectangle reads as a floating widget no
/// matter how it is coloured; the S-curve is what makes it read as moulded into the bezel,
/// because it is the same profile the MacBook notch uses where it meets the menu bar.
///
/// Traced from the reference at pixel level, the leading boundary does this:
///
///     screen edge ─┐
///                  │  concave   (the wallpaper bows into the slab)
///                  ╰─╮
///                    ╰──╮  convex   (the slab bows into the wallpaper)
///                       ╰──────  straight leading edge
///
/// The curves are quadratic with the **control point placed at the raw corner**, which is the
/// technique DynamicNotchKit and boring.notch both use. Because each curve's endpoints are
/// inset by the radius while the control sits at the corner itself, the curve bulges away from
/// the fill on the concave side without ever computing an arc centre outside the shape. It also
/// lands closer to Apple's continuous curvature than a true circular arc would.
///
/// The trailing edge has no radius at all: it bleeds off the screen.
struct EdgeSlab: Shape {
    /// Concave transition where the slab meets the flush screen edge, top and bottom.
    var edgeRadius: CGFloat = 24
    /// Convex rounding on the leading face.
    var leadingRadius: CGFloat = 26
    /// How tall the S-curve is relative to how wide it is.
    ///
    /// The reference is **elliptical, not circular**: its S runs the full 187px slab width but
    /// only ~120px vertically, a ratio of about 0.64. Using equal radii on both axes — the
    /// obvious implementation — produces a curve half again too tall, and the slab reads as a
    /// lozenge instead of something moulded into the edge.
    var verticalRatio: CGFloat = 0.64

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(edgeRadius, leadingRadius) }
        set { edgeRadius = newValue.first; leadingRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        // Guard against radii exceeding the box; without this a narrow slab self-intersects
        // and renders as a bowtie.
        let leadX = max(0, min(leadingRadius, rect.width))
        let edgeX = max(0, min(edgeRadius, rect.width - leadX))
        let leadY = leadX * verticalRatio
        let edgeY = edgeX * verticalRatio
        guard rect.height > (leadY + edgeY) * 2 else {
            return Path(rect)
        }

        var p = Path()
        // Flush top corner, hard against the screen edge.
        p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        // Concave: sweeps down and inward, control at the corner.
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - edgeX, y: rect.minY + edgeY),
            control: CGPoint(x: rect.maxX, y: rect.minY + edgeY))
        p.addLine(to: CGPoint(x: rect.minX + leadX, y: rect.minY + edgeY))
        // Convex: the slab's own rounded shoulder.
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY + edgeY + leadY),
            control: CGPoint(x: rect.minX, y: rect.minY + edgeY))
        // Straight leading edge.
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - edgeY - leadY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + leadX, y: rect.maxY - edgeY),
            control: CGPoint(x: rect.minX, y: rect.maxY - edgeY))
        p.addLine(to: CGPoint(x: rect.maxX - edgeX, y: rect.maxY - edgeY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY - edgeY))
        // closeSubpath runs straight back up the flush edge.
        p.closeSubpath()
        return p
    }
}

/// A rounded rectangle with a tail pointing at the slab, so the popover is visibly *about* a
/// specific ring rather than floating near it.
struct CalloutBubble: Shape {
    var cornerRadius: CGFloat = 14
    var tailWidth: CGFloat = 13
    var tailHeight: CGFloat = 22
    /// Y of the tail tip, in this shape's own coordinate space. Driven by the ring's centre.
    var tailY: CGFloat
    /// Tail points left instead of right, for a slab moulded into the left edge.
    var onLeading: Bool = false

    var animatableData: CGFloat {
        get { tailY }
        set { tailY = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: onLeading ? rect.minX + tailWidth : rect.minX,
                          y: rect.minY,
                          width: max(0, rect.width - tailWidth),
                          height: rect.height)

        var p = Path(roundedRect: body, cornerRadius: cornerRadius, style: .continuous)

        // Keep the tail on the straight part of the edge; a tail growing out of a corner arc
        // looks broken.
        let minY = body.minY + cornerRadius + tailHeight / 2
        let maxY = body.maxY - cornerRadius - tailHeight / 2
        guard maxY > minY else { return p }
        let y = min(max(tailY, minY), maxY)

        // Base sits on the body edge nearest the slab; the tip reaches the outer edge.
        let baseX = onLeading ? body.minX + 1 : body.maxX - 1
        let tipX  = onLeading ? rect.minX : rect.maxX
        let ctrlX = onLeading ? rect.minX + tailWidth * 0.35 : rect.maxX - tailWidth * 0.35

        var tail = Path()
        tail.move(to: CGPoint(x: baseX, y: y - tailHeight / 2))
        // Slight curvature on the way to the tip keeps it from looking like a paper dart.
        tail.addQuadCurve(to: CGPoint(x: tipX, y: y),
                          control: CGPoint(x: ctrlX, y: y - tailHeight * 0.18))
        tail.addQuadCurve(to: CGPoint(x: baseX, y: y + tailHeight / 2),
                          control: CGPoint(x: ctrlX, y: y + tailHeight * 0.18))
        tail.closeSubpath()
        p.addPath(tail)
        return p
    }
}
