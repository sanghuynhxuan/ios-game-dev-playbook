import Foundation
import simd

typealias V3 = SIMD3<Float>

/// Tangent and bitangent of one triangle from positions and UVs (v pointing UP, OpenGL convention).
/// Both vectors are not unit length: |T| = 1 / (UV stretch). Normalize after averaging per vertex.
func triangleTangents(p0: V3, p1: V3, p2: V3, uv0: SIMD2<Float>, uv1: SIMD2<Float>, uv2: SIMD2<Float>) -> (t: V3, b: V3) {
    let e1 = p1 - p0, e2 = p2 - p0
    let du1 = uv1.x - uv0.x, dv1 = uv1.y - uv0.y
    let du2 = uv2.x - uv0.x, dv2 = uv2.y - uv0.y
    let r = 1 / (du1 * dv2 - du2 * dv1)
    return ((e1 * dv2 - e2 * dv1) * r, (e2 * du1 - e1 * du2) * r)
}

/// Orthonormal TBN frame. Handedness w = +1 if cross(N, T) points along the UV bitangent, else -1 (mirrored UVs).
struct TBN {
    var t: V3, b: V3, n: V3
    init(normal: V3, tangent: V3, bitangent: V3) {
        n = simd_normalize(normal)
        t = simd_normalize(tangent - n * simd_dot(n, tangent))          // Gram-Schmidt
        let w: Float = simd_dot(simd_cross(n, t), bitangent) < 0 ? -1 : 1
        b = simd_cross(n, t) * w
    }
    func toWorld(_ v: V3) -> V3 { t * v.x + b * v.y + n * v.z }
}

/// Decode an 8 bit RGB normal map texel. flipGreen converts between OpenGL (+Y up) and DirectX (+Y down) maps.
func decodeNormal(r: UInt8, g: UInt8, b: UInt8, flipGreen: Bool = false) -> V3 {
    var n = V3(Float(r), Float(g), Float(b)) / 255 * 2 - 1
    if flipGreen { n.y = -n.y }
    return simd_normalize(n)
}
func encodeNormal(_ n: V3) -> (UInt8, UInt8, UInt8) {
    let c = (simd_normalize(n) * 0.5 + 0.5) * 255
    return (UInt8(c.x.rounded()), UInt8(c.y.rounded()), UInt8(c.z.rounded()))
}

/// Tangent space normal from a height field slope (dh/ds, dh/dt measured along T and B in world units).
func normalFromSlope(dhds: Float, dhdt: Float, strength: Float = 1) -> V3 {
    simd_normalize(V3(-dhds * strength, -dhdt * strength, 1))
}

/// Equirectangular UV of a unit direction on a sphere. u grows to the RIGHT when seen from outside, v grows UP.
func sphereUV(_ d: V3) -> SIMD2<Float> {
    SIMD2(0.5 - atan2f(d.z, d.x) / (2 * .pi), 0.5 + asinf(max(-1, min(1, d.y))) / .pi)
}
/// Analytic tangent frame of that mapping (T along +u, B along +v, N outward). Undefined at the poles.
func sphereFrame(_ d: V3) -> TBN {
    let phi = atan2f(d.z, d.x), theta = asinf(max(-1, min(1, d.y)))
    let t = V3(sinf(phi), 0, -cosf(phi))
    let b = V3(-sinf(theta) * cosf(phi), cosf(theta), -sinf(theta) * sinf(phi))
    return TBN(normal: d, tangent: t, bitangent: b)
}
func lambert(_ n: V3, _ l: V3) -> Float { max(0, simd_dot(simd_normalize(n), simd_normalize(l))) }
