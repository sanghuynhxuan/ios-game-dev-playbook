import Foundation

struct RGBA { var r: Float, g: Float, b: Float, a: Float }

/// "Over" with straight (non-premultiplied) alpha: src over dst. dst is assumed opaque or straight.
func overStraight(_ s: RGBA, _ d: RGBA) -> RGBA {
    let a = s.a + d.a * (1 - s.a)
    if a <= 0 { return RGBA(r: 0, g: 0, b: 0, a: 0) }
    return RGBA(r: (s.r * s.a + d.r * d.a * (1 - s.a)) / a,
                g: (s.g * s.a + d.g * d.a * (1 - s.a)) / a,
                b: (s.b * s.a + d.b * d.a * (1 - s.a)) / a, a: a)
}

/// "Over" with premultiplied alpha (rgb already multiplied by a): out = src + dst * (1 - src.a).
func overPremult(_ s: RGBA, _ d: RGBA) -> RGBA {
    RGBA(r: s.r + d.r * (1 - s.a), g: s.g + d.g * (1 - s.a), b: s.b + d.b * (1 - s.a), a: s.a + d.a * (1 - s.a))
}
func premultiply(_ c: RGBA) -> RGBA { RGBA(r: c.r * c.a, g: c.g * c.a, b: c.b * c.a, a: c.a) }
func unpremultiply(_ c: RGBA) -> RGBA { c.a > 0 ? RGBA(r: c.r / c.a, g: c.g / c.a, b: c.b / c.a, a: c.a) : c }

/// The blend most iOS games use: sourceRGB * sourceAlpha + dest * (1 - sourceAlpha). Same as overStraight onto an opaque target.
func blendClassic(_ s: RGBA, onto d: RGBA) -> RGBA {
    RGBA(r: s.r * s.a + d.r * (1 - s.a), g: s.g * s.a + d.g * (1 - s.a), b: s.b * s.a + d.b * (1 - s.a), a: 1)
}

struct Layer { var color: RGBA; var depth: Float }   // depth = distance from the camera

/// Draw layers in the given order onto an opaque background using the classic blend.
func composite(_ layers: [Layer], background: RGBA) -> RGBA {
    layers.reduce(background) { blendClassic($1.color, onto: $0) }
}
func sortedBackToFront(_ layers: [Layer]) -> [Layer] { layers.sorted { $0.depth > $1.depth } }

/// Weighted blended order independent transparency (McGuire and Bavoil style), reference implementation.
/// weight(z, a) is any positive function that favors near layers; the result does not depend on submission order.
func wboit(_ layers: [Layer], background: RGBA, weight: (Float, Float) -> Float = { z, a in a * max(0.01, 3000 / (1 + powf(z / 10, 4))) }) -> RGBA {
    var accum = SIMD3<Float>(0, 0, 0), accumA: Float = 0, revealage: Float = 1
    for l in layers {
        let w = weight(l.depth, l.color.a)
        accum += SIMD3(l.color.r, l.color.g, l.color.b) * l.color.a * w
        accumA += l.color.a * w
        revealage *= (1 - l.color.a)
    }
    if accumA < 1e-5 { return background }
    let avg = accum / accumA
    return RGBA(r: avg.x * (1 - revealage) + background.r * revealage,
                g: avg.y * (1 - revealage) + background.g * revealage,
                b: avg.z * (1 - revealage) + background.b * revealage, a: 1)
}
