import SwiftUI

/// Colour, built in OKLCH rather than picked by eye.
///
/// # Why not sRGB
///
/// Linear interpolation between two hex values cuts through the middle of perceptual space and
/// lands near neutral. Blending #0072B2 and #D55E00 halfway in sRGB gives #6A6859 — a khaki
/// grey with almost no chroma, against endpoints that are strongly coloured. Any animated
/// severity transition done that way visibly greys out in the middle. OKLab (Ottosson) is
/// designed so a straight line between two colours stays perceptually sensible.
enum OK {

    // MARK: sRGB <-> OKLab

    static func srgbToLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func linearToSRGB(_ c: Double) -> Double {
        c <= 0.0031308 ? c * 12.92 : 1.055 * pow(max(c, 0), 1 / 2.4) - 0.055
    }

    /// L, C, H — lightness 0...1, chroma, hue in degrees.
    struct LCH {
        var l: Double
        var c: Double
        var h: Double
    }

    static func lch(_ l: Double, _ c: Double, _ h: Double) -> LCH { LCH(l: l, c: c, h: h) }

    static func color(_ v: LCH) -> Color {
        let rad = v.h * .pi / 180
        let a = v.c * cos(rad)
        let b = v.c * sin(rad)

        let l_ = v.l + 0.3963377774 * a + 0.2158037573 * b
        let m_ = v.l - 0.1055613458 * a - 0.0638541728 * b
        let s_ = v.l - 0.0894841775 * a - 1.2914855480 * b

        let l3 = l_ * l_ * l_, m3 = m_ * m_ * m_, s3 = s_ * s_ * s_

        let r =  4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3
        let g = -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3
        let bl = -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3

        return Color(red:   min(max(linearToSRGB(r), 0), 1),
                     green: min(max(linearToSRGB(g), 0), 1),
                     blue:  min(max(linearToSRGB(bl), 0), 1))
    }

    /// Interpolates in OKLCH, taking the shorter way around the hue circle.
    static func mix(_ a: LCH, _ b: LCH, _ t: Double) -> LCH {
        let t = min(max(t, 0), 1)
        var dh = b.h - a.h
        if dh > 180 { dh -= 360 }
        if dh < -180 { dh += 360 }
        return LCH(l: a.l + (b.l - a.l) * t,
                   c: a.c + (b.c - a.c) * t,
                   h: a.h + dh * t)
    }
}

/// The severity ramp.
///
/// These are the reference's own colours, sampled from it: green `#00FF89`, yellow `#F0FF00`,
/// orange-red `#FF3C00`. Saturated and punchy on black, which is the point — the slab reads as
/// hardware and the arcs read as indicator LEDs.
///
/// An earlier pass replaced them with a "perceptually correct" Okabe-Ito ramp and then an OKLCH
/// one. Both were defensible on paper and both looked wrong: the mid-tones went khaki and the
/// over-budget state went washed-out magenta. Perceptual uniformity is the right tool for a
/// heatmap where every step must be discriminable; it is the wrong tool for a three-state
/// indicator whose whole job is to be instantly legible at 26pt. The reference wins.
///
/// Accessibility is not sacrificed to get there, because hue was never the only channel:
/// `Theme.strokeWidth(for:)` thickens the arc and `Theme.percentWeight(for:)` bolds the numeral
/// as headroom runs out, so severity still survives colour blindness and greyscale. Interpolation
/// happens in OKLCH so the blends between these stops stay clean instead of greying out.
enum Severity {
    /// Sampled from the reference mockup.
    static let safe    = OK.lch(0.86, 0.212, 158)   // ~#00FF89
    static let caution = OK.lch(0.94, 0.196, 110)   // ~#F0FF00
    static let hot     = OK.lch(0.65, 0.246,  33)   // ~#FF3C00

    /// Over budget: a deeper, darker red. Distinct from "hot" by lightness rather than by
    /// jumping to an unrelated hue, which read as arbitrary.
    static let over    = OK.lch(0.52, 0.215,  27)

    /// Colour for a 0...1 utilisation, interpolated in OKLCH so mid-values stay saturated.
    static func color(_ utilization: Double) -> Color {
        let u = min(max(utilization, 0), 1)
        // Hold green through the comfortable range instead of drifting immediately, so
        // "plenty left" reads as one state rather than a gradient.
        if u <= 0.30 { return OK.color(safe) }
        if u <= 0.62 { return OK.color(OK.mix(safe, caution, (u - 0.30) / 0.32)) }
        return OK.color(OK.mix(caution, hot, (u - 0.62) / 0.38))
    }

    static var overBudget: Color { OK.color(over) }
}

/// Surfaces, built on an elevation scale rather than three unrelated blacks.
///
/// Pure #000000 is wrong here. This runs on a MacBook — LCD/mini-LED, not OLED — so the
/// arguments for true black do not apply, while its failure mode does: halation, the visible
/// glow around bright content on a pure-black field, which is exactly what makes a surface look
/// cheap. Apple's own dark chrome is never a flat fill either. Material's dark baseline is
/// #121212 for the same reason, and elevation is expressed by lightening a surface as it rises.
enum Surface {
    /// The slab: the ground plane.
    /// The reference slab is true black and it is meant to read as an extension of the notch,
    /// which is also true black. A near-black would sit a shade off the hardware it abuts.
    static let slab = Color.black
    /// The badge face, one step up.
    static let face = Color(white: 0.110)          // #1C1C1C
    /// The callout floats above everything, so it is the lightest.
    static let callout = Color(white: 0.055)       // just clear of the slab, so it reads as floating
    /// Track behind an arc or bar.
    static let track = Color(white: 0.227)         // #3A3A3A

    /// Hairline that says "this floats", paired with the contact shadow below.
    static let hairline = Color.white.opacity(0.12)

    /// Text ramp aligned to Apple's dark-mode label opacities. Primary is 92%, not pure white:
    /// full white on near-black halates.
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.60)
    static let textTertiary = Color.white.opacity(0.38)
}
