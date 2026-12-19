import Foundation

/// 2D side view of shadow mapping with an orthographic light. Everything is in world units.
/// Light travels in direction (cos e, -sin e) where e is the elevation angle above the horizon (light shines down and to +x).
struct Light2D {
    let elevation: Float            // radians, 0 < e < 90 degrees
    var dir: SIMD2<Float> { SIMD2(cosf(elevation), -sinf(elevation)) }
    /// Axis perpendicular to the light direction: texels of the shadow map live on this axis.
    var perp: SIMD2<Float> { SIMD2(sinf(elevation), cosf(elevation)) }
}

struct ShadowMap2D {
    let light: Light2D
    let texel: Float          // world size of one texel along the perpendicular axis
    private(set) var depth: [Float]   // light-space depth of the first surface hit, per texel
    let origin: Float         // perpendicular coordinate of texel 0's left edge

    /// Render the ground plane y = 0 (x from -50 to 50) plus an optional vertical wall at x = 0, height h (a thin wall).
    init(light: Light2D, texel: Float, origin: Float, count: Int, wallHeight: Float) {
        self.light = light; self.texel = texel; self.origin = origin
        depth = Array(repeating: .infinity, count: count)
        for i in 0..<count {
            let s = origin + (Float(i) + 0.5) * texel        // sample the texel CENTER, like a rasterizer
            // ray: P(t) = s * perp + t * dir ... parametrize by depth t along dir, start far toward the light.
            // ground hit: y = 0
            let p = light.perp, d = light.dir
            var best = Float.infinity
            // ground: s*p.y + t*d.y = 0
            let tg = -(s * p.y) / d.y
            best = min(best, tg)
            if wallHeight > 0 {
                // wall: x = 0, y in 0...h:  s*p.x + t*d.x = 0
                let tw = -(s * p.x) / d.x
                let yw = s * p.y + tw * d.y
                if yw >= 0 && yw <= wallHeight { best = min(best, tw) }
            }
            depth[i] = best
        }
    }

    /// Nearest-texel lookup of the depth at perpendicular coordinate s.
    func lookup(_ s: Float) -> Float {
        let i = Int(floorf((s - origin) / texel))
        return (i >= 0 && i < depth.count) ? depth[i] : .infinity
    }

    /// Fragment at world position p is shadowed if it is farther from the light than the stored depth plus bias.
    func shadowed(_ p: SIMD2<Float>, bias: Float) -> Bool {
        let s = dot2(p, light.perp), t = dot2(p, light.dir)
        return t - bias > lookup(s)
    }

    /// Percentage closer filtering over (2k+1) taps; returns the lit fraction 0...1.
    func litFraction(_ p: SIMD2<Float>, bias: Float, k: Int) -> Float {
        let s0 = dot2(p, light.perp), t = dot2(p, light.dir)
        var lit = 0
        for j in -k...k { if !(t - bias > lookup(s0 + Float(j) * texel)) { lit += 1 } }
        return Float(lit) / Float(2 * k + 1)
    }
}

func dot2(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.x + a.y * b.y }

/// Slope scaled bias for a surface whose normal makes angle theta with the light: constant + k * texel * tan(theta), clamped.
func slopeScaledBias(constant c: Float, k: Float, texel: Float, cosTheta: Float, maxTan: Float = 10) -> Float {
    let sinTheta = sqrtf(max(0, 1 - cosTheta * cosTheta))
    let tanTheta = min(maxTan, sinTheta / max(cosTheta, 1e-4))
    return c + k * texel * tanTheta
}
