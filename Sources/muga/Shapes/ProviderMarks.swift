import SwiftUI
import MugaKit

/// Original marks, deliberately not the providers' trademarks.
///
/// Anthropic's terms permit third-party use of their marks only with prior written permission
/// and forbid alteration. The popular multi-provider trackers ship traced copies of the real
/// logos with no licence, which is common practice rather than a safe one. These are original
/// geometric primitives that read as the right *family* at 15pt without reproducing anyone's
/// mark, and each has a different construction so the three are distinguishable by silhouette.
///
/// # Why these are built the way they are
///
/// The first attempt was a ten-ray burst around a filled hub, and it failed for documented
/// reasons. Anti-aliasing softens a hairline's edges regardless of nominal width, so a ~1pt ray
/// at 15pt loses a third to a half of its effective contrast; ten of them leave almost no
/// counter space and fuse into a fuzzy disc, at which point the separate hub becomes the
/// dominant shape and the whole thing reads as a gear. Apple redraws SF Symbols per optical
/// size rather than scaling one master for exactly this reason.
///
/// So: **few elements, thick strokes, generous counters, and no separate hub** — the centre is
/// formed by letting the arms fuse, never drawn as its own disc. Asymmetry is also deliberate:
/// evenly-spaced equal arms read as a generic sun, and irregularity is both more distinctive
/// and further from any real mark.

/// Three thick arms of unequal length radiating from a fused core. Stands in for Claude.
///
/// Built from **stroked line segments**, not filled polygons. The polygon version produced
/// notches at every arm tip and a hole through the middle: `Path` fills with the non-zero
/// winding rule, and hand-wound quads alternate orientation depending on their angle, so
/// overlapping subpaths cancelled instead of merging. Stroking sidesteps winding entirely and
/// gives correctly rounded tips for free.
///
/// Taper comes from a second, shorter, thicker stroke over the first — the arm reads heavier at
/// the root without needing a tapered outline.
struct AsymmetricSpark: Shape {
    /// Degrees, 0 = twelve o'clock. Deliberately not evenly divided.
    var angles: [Double] = [-90, -39, 12, 63, 114, 165, 216]
    /// Arm lengths as a fraction of the outer radius. Deliberately unequal.
    var lengths: [CGFloat] = [1.00, 0.64, 0.88, 0.58, 0.82, 0.68, 0.90]
    /// Stroke width at the tip, as a fraction of the radius.
    var tipWidth: CGFloat = 0.19
    /// Stroke width at the root.
    var baseWidth: CGFloat = 0.28

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        var path = Path()

        for (angle, lengthFraction) in zip(angles, lengths) {
            let theta = angle * .pi / 180
            let dir = CGVector(dx: sin(theta), dy: -cos(theta))
            let end = CGPoint(x: c.x + dir.dx * r * lengthFraction,
                              y: c.y + dir.dy * r * lengthFraction)

            var arm = Path()
            arm.move(to: c)
            arm.addLine(to: end)
            path.addPath(arm.strokedPath(
                StrokeStyle(lineWidth: r * tipWidth, lineCap: .round)))

            // Heavier root: a stub over the inner third of the same arm.
            let root = CGPoint(x: c.x + dir.dx * r * lengthFraction * 0.34,
                               y: c.y + dir.dy * r * lengthFraction * 0.34)
            var stub = Path()
            stub.move(to: c)
            stub.addLine(to: root)
            path.addPath(stub.strokedPath(
                StrokeStyle(lineWidth: r * baseWidth, lineCap: .round)))
        }
        return path
    }
}

/// Three thick open arcs at irregular rotations, reading as an interlock. Stands in for Codex.
struct InterlockArcs: Shape {
    /// Start angle and sweep per arc, in degrees. Irregular on purpose.
    var arcs: [(start: Double, sweep: Double, radius: CGFloat)] = [
        (start: -40, sweep: 210, radius: 0.86),
        (start: 120, sweep: 175, radius: 0.60),
        (start: 250, sweep: 150, radius: 0.34),
    ]
    var lineWidth: CGFloat = 0.24

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        var path = Path()
        for arc in arcs {
            var sub = Path()
            sub.addArc(center: c,
                       radius: r * arc.radius,
                       startAngle: .degrees(arc.start),
                       endAngle: .degrees(arc.start + arc.sweep),
                       clockwise: false)
            path.addPath(sub.strokedPath(
                StrokeStyle(lineWidth: r * lineWidth, lineCap: .round)))
        }
        return path
    }
}

/// Four-point concave star — the generic "sparkle" primitive. Held for a third provider.
struct FourPointSparkle: Shape {
    var waist: CGFloat = 0.26

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let tips = [CGPoint(x: c.x, y: c.y - r), CGPoint(x: c.x + r, y: c.y),
                    CGPoint(x: c.x, y: c.y + r), CGPoint(x: c.x - r, y: c.y)]
        var p = Path()
        p.move(to: tips[0])
        for i in 0..<4 {
            let next = tips[(i + 1) % 4]
            let mid = CGPoint(x: (tips[i].x + next.x) / 2, y: (tips[i].y + next.y) / 2)
            let ctrl = CGPoint(x: mid.x + (c.x - mid.x) * (1 - waist),
                               y: mid.y + (c.y - mid.y) * (1 - waist))
            p.addQuadCurve(to: next, control: ctrl)
        }
        p.closeSubpath()
        return p
    }
}

/// Picks the mark for a provider, at an optical size appropriate to the rendered scale.
struct ProviderMark: View {
    let provider: Provider
    var size: CGFloat

    /// Below ~18pt the arms need proportionally more weight to survive anti-aliasing. Apple
    /// redraws symbols per optical size for the same reason; scaling one master does not work.
    private var small: Bool { size < 18 }

    var body: some View {
        Group {
            switch provider {
            case .claude:
                // Seven arms: three reads as a tripod, and past eight they fuse at 15pt.
                // An odd count also sits further from any real mark.
                AsymmetricSpark(tipWidth: small ? 0.24 : 0.19,
                                baseWidth: small ? 0.34 : 0.28)
            case .codex:
                InterlockArcs(lineWidth: small ? 0.30 : 0.24)
            }
        }
        .frame(width: size, height: size)
    }
}
