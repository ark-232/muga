import SwiftUI
import MugaKit

/// Original marks, deliberately not the providers' trademarks.
///
/// Anthropic's published terms permit third-party use of their marks only with prior written
/// approval and forbid any alteration; OpenAI and Google are comparable. The popular
/// multi-provider trackers ship traced copies of the real logos with no licence, which is
/// common practice rather than a safe one. These are original geometric primitives that read as
/// the right *family* at 14pt without reproducing anyone's mark, and each has a different
/// rotational symmetry so the three are distinguishable by silhouette alone.

/// Radiating burst. Order-N symmetry, tapered rays. Stands in for Claude.
struct RadialBurst: Shape {
    var rays: Int = 10
    /// Where the ray bases sit, as a fraction of the outer radius.
    var innerRatio: CGFloat = 0.30
    /// Half-width of each ray at its base, in degrees.
    var rayHalfAngle: Double = 9

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * innerRatio
        let step = 360.0 / Double(rays)

        func pt(_ deg: Double, _ r: CGFloat) -> CGPoint {
            let a = deg * .pi / 180
            return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
        }

        var p = Path()
        for i in 0..<rays {
            let mid = Double(i) * step - 90
            p.move(to: pt(mid - rayHalfAngle, inner))
            // A hair of rounding at the tip stops the rays reading as needles at small sizes.
            p.addLine(to: pt(mid - rayHalfAngle * 0.28, outer))
            p.addQuadCurve(to: pt(mid + rayHalfAngle * 0.28, outer), control: pt(mid, outer * 1.02))
            p.addLine(to: pt(mid + rayHalfAngle, inner))
            p.closeSubpath()
        }
        // A small hub keeps the rays visually joined.
        p.addEllipse(in: CGRect(x: c.x - inner * 0.62, y: c.y - inner * 0.62,
                                width: inner * 1.24, height: inner * 1.24))
        return p
    }
}

/// Six capsule petals fanned around a hub. Order-6 symmetry. Stands in for Codex.
struct PetalRosette: Shape {
    var petals: Int = 6
    // The petals must not reach the centre or the mark fills in and reads as a blob rather
    // than a rosette. Inner extent is offset - length/2, kept comfortably above zero.
    var petalLength: CGFloat = 0.54
    var petalWidth: CGFloat = 0.30
    var offset: CGFloat = 0.44

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        var p = Path()
        for i in 0..<petals {
            let deg = Double(i) * (360.0 / Double(petals)) - 90
            let a = deg * .pi / 180
            let centre = CGPoint(x: c.x + r * offset * CGFloat(cos(a)),
                                 y: c.y + r * offset * CGFloat(sin(a)))
            let w = r * petalWidth, l = r * petalLength
            let capsule = CGRect(x: centre.x - w / 2, y: centre.y - l / 2, width: w, height: l)
            var sub = Path(roundedRect: capsule, cornerRadius: w / 2, style: .continuous)
            // Rotate each capsule about its own centre so the petals fan rather than stack.
            sub = sub.applying(
                CGAffineTransform(translationX: centre.x, y: centre.y)
                    .rotated(by: a + .pi / 2)
                    .translatedBy(x: -centre.x, y: -centre.y))
            p.addPath(sub)
        }
        return p
    }
}

/// Four-point concave star — the generic "sparkle" primitive. Stands in for Gemini.
struct FourPointSparkle: Shape {
    /// How far the sides are pinched toward the centre. Lower is sharper.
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
            // Control point pulled toward the centre creates the concave side.
            let mid = CGPoint(x: (tips[i].x + next.x) / 2, y: (tips[i].y + next.y) / 2)
            let ctrl = CGPoint(x: mid.x + (c.x - mid.x) * (1 - waist),
                               y: mid.y + (c.y - mid.y) * (1 - waist))
            p.addQuadCurve(to: next, control: ctrl)
        }
        p.closeSubpath()
        return p
    }
}

/// Picks the mark for a provider.
struct ProviderMark: View {
    let provider: Provider
    var size: CGFloat

    var body: some View {
        Group {
            switch provider {
            case .claude: RadialBurst()
            case .codex:  PetalRosette()
            }
        }
        .frame(width: size, height: size)
    }
}
