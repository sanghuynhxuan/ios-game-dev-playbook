import Foundation

/// Integer hash (xorshift-multiply style). Same input always gives the same output on every device.
@inline(__always) func hash2(_ x: Int32, _ y: Int32, seed: UInt32) -> UInt32 {
    var h = UInt32(bitPattern: x) &* 0x27d4eb2d ^ UInt32(bitPattern: y) &* 0x165667b1 ^ seed &* 0x9e3779b1
    h ^= h >> 15; h = h &* 0x85ebca6b
    h ^= h >> 13; h = h &* 0xc2b2ae35
    h ^= h >> 16
    return h
}
func rand01(_ x: Int32, _ y: Int32, seed: UInt32) -> Float { Float(hash2(x, y, seed: seed) >> 8) / Float(1 << 24) }

@inline(__always) func quintic(_ t: Float) -> Float { t * t * t * (t * (t * 6 - 15) + 10) }   // 6t^5 - 15t^4 + 10t^3
@inline(__always) func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

/// Value noise: random value per lattice point, smooth interpolation. Range 0...1.
func valueNoise(_ x: Float, _ y: Float, seed: UInt32 = 0) -> Float {
    let xi = Int32(floorf(x)), yi = Int32(floorf(y))
    let fx = x - Float(xi), fy = y - Float(yi)
    let u = quintic(fx), v = quintic(fy)
    let a = rand01(xi, yi, seed: seed), b = rand01(xi + 1, yi, seed: seed)
    let c = rand01(xi, yi + 1, seed: seed), d = rand01(xi + 1, yi + 1, seed: seed)
    return lerp(lerp(a, b, u), lerp(c, d, u), v)
}

/// 8 unit-ish gradients (diagonals and axes). Chosen by hash.
private let grads: [SIMD2<Float>] = [[1, 0], [-1, 0], [0, 1], [0, -1], [0.7071, 0.7071], [-0.7071, 0.7071], [0.7071, -0.7071], [-0.7071, -0.7071]]
@inline(__always) func gradient(_ x: Int32, _ y: Int32, _ seed: UInt32) -> SIMD2<Float> { grads[Int(hash2(x, y, seed: seed) & 7)] }

/// Gradient (Perlin) noise, range about -1...1 (exactly 0 at lattice points).
func perlin(_ x: Float, _ y: Float, seed: UInt32 = 0) -> Float {
    let xi = Int32(floorf(x)), yi = Int32(floorf(y))
    let fx = x - Float(xi), fy = y - Float(yi)
    func dotG(_ ox: Int32, _ oy: Int32) -> Float {
        let g = gradient(xi + ox, yi + oy, seed)
        return g.x * (fx - Float(ox)) + g.y * (fy - Float(oy))
    }
    let u = quintic(fx), v = quintic(fy)
    return lerp(lerp(dotG(0, 0), dotG(1, 0), u), lerp(dotG(0, 1), dotG(1, 1), u), v) * 1.414   // scale toward -1...1
}

/// 2D simplex noise (triangle lattice, fewer directional artifacts, 3 corners instead of 4). Range about -1...1.
func simplex(_ x: Float, _ y: Float, seed: UInt32 = 0) -> Float {
    let F2: Float = 0.3660254, G2: Float = 0.2113249
    let s = (x + y) * F2
    let i = Int32(floorf(x + s)), j = Int32(floorf(y + s))
    let t = Float(i + j) * G2
    let x0 = x - (Float(i) - t), y0 = y - (Float(j) - t)
    let (i1, j1): (Int32, Int32) = x0 > y0 ? (1, 0) : (0, 1)
    let x1 = x0 - Float(i1) + G2, y1 = y0 - Float(j1) + G2
    let x2 = x0 - 1 + 2 * G2, y2 = y0 - 1 + 2 * G2
    func corner(_ dx: Float, _ dy: Float, _ gi: Int32, _ gj: Int32) -> Float {
        var t = 0.5 - dx * dx - dy * dy
        if t < 0 { return 0 }
        t *= t
        let g = gradient(gi, gj, seed)
        return t * t * (g.x * dx + g.y * dy)
    }
    return 70 * (corner(x0, y0, i, j) + corner(x1, y1, i + i1, j + j1) + corner(x2, y2, i + 1, j + 1))
}

/// Fractal Brownian motion: sum octaves, each with `lacunarity` times the frequency and `gain` times the amplitude.
func fbm(_ x: Float, _ y: Float, octaves: Int = 5, lacunarity: Float = 2, gain: Float = 0.5, seed: UInt32 = 0, base: (Float, Float, UInt32) -> Float = { perlin($0, $1, seed: $2) }) -> Float {
    var amp: Float = 1, freq: Float = 1, sum: Float = 0, norm: Float = 0
    for o in 0..<octaves {
        sum += amp * base(x * freq, y * freq, seed &+ UInt32(o) &* 101)
        norm += amp
        amp *= gain; freq *= lacunarity
    }
    return sum / norm
}

/// Domain warp: sample fbm at a position pushed by two other fbm fields.
func warped(_ x: Float, _ y: Float, strength: Float = 1.5, seed: UInt32 = 0) -> Float {
    let qx = fbm(x, y, octaves: 4, seed: seed &+ 11)
    let qy = fbm(x + 5.2, y + 1.3, octaves: 4, seed: seed &+ 29)
    return fbm(x + strength * qx, y + strength * qy, octaves: 5, seed: seed)
}

/// Make noise tile with period `p` lattice cells: wrap lattice coordinates (value noise only).
func tileableValue(_ x: Float, _ y: Float, period: Int32, seed: UInt32 = 0) -> Float {
    let xi = Int32(floorf(x)), yi = Int32(floorf(y))
    let fx = x - Float(xi), fy = y - Float(yi)
    func r(_ a: Int32, _ b: Int32) -> Float { rand01(((a % period) + period) % period, ((b % period) + period) % period, seed: seed) }
    let u = quintic(fx), v = quintic(fy)
    return lerp(lerp(r(xi, yi), r(xi + 1, yi), u), lerp(r(xi, yi + 1), r(xi + 1, yi + 1), u), v)
}
