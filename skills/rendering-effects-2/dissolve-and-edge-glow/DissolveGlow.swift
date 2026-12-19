import Foundation
import simd

/// Deterministic SplitMix64 generator for reproducible tests.
public struct SplitMix64 {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    public mutating func nextFloat() -> Float {
        Float(nextUInt64() >> 40) / Float(1 << 24)
    }
}

public func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
    if edge1 <= edge0 {
        return x >= edge1 ? 1.0 : 0.0
    }
    let t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)
}

@inline(__always)
private func hash3(_ ix: Int32, _ iy: Int32, _ iz: Int32, _ seed: UInt32) -> Float {
    var h = UInt32(bitPattern: ix) &* 374761393
    h &+= UInt32(bitPattern: iy) &* 668265263
    h &+= UInt32(bitPattern: iz) &* 2147483647
    h ^= seed &* 1274126177
    h = (h ^ (h >> 13)) &* 1274126177
    h ^= (h >> 16)
    return Float(h & 0x00FFFFFF) / Float(0x00FFFFFF)
}

@inline(__always)
private func fade(_ t: Float) -> Float {
    t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
}

@inline(__always)
private func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float {
    a + (b - a) * t
}

/// Deterministic 2D value noise in [0, 1].
public func valueNoise2D(_ p: SIMD2<Float>, seed: UInt32 = 1337) -> Float {
    let fx = floor(p.x)
    let fy = floor(p.y)
    let ix = Int32(fx)
    let iy = Int32(fy)
    let ux = fade(p.x - fx)
    let uy = fade(p.y - fy)

    let a = hash3(ix,     iy,     0, seed)
    let b = hash3(ix + 1, iy,     0, seed)
    let c = hash3(ix,     iy + 1, 0, seed)
    let d = hash3(ix + 1, iy + 1, 0, seed)

    return lerp(lerp(a, b, ux), lerp(c, d, ux), uy)
}

/// Deterministic 3D value noise in [0, 1].
public func valueNoise3D(_ p: SIMD3<Float>, seed: UInt32 = 1337) -> Float {
    let fx = floor(p.x)
    let fy = floor(p.y)
    let fz = floor(p.z)
    let ix = Int32(fx)
    let iy = Int32(fy)
    let iz = Int32(fz)
    let ux = fade(p.x - fx)
    let uy = fade(p.y - fy)
    let uz = fade(p.z - fz)

    let n000 = hash3(ix,     iy,     iz,     seed)
    let n100 = hash3(ix + 1, iy,     iz,     seed)
    let n010 = hash3(ix,     iy + 1, iz,     seed)
    let n110 = hash3(ix + 1, iy + 1, iz,     seed)
    let n001 = hash3(ix,     iy,     iz + 1, seed)
    let n101 = hash3(ix + 1, iy,     iz + 1, seed)
    let n011 = hash3(ix,     iy + 1, iz + 1, seed)
    let n111 = hash3(ix + 1, iy + 1, iz + 1, seed)

    let x00 = lerp(n000, n100, ux)
    let x10 = lerp(n010, n110, ux)
    let x01 = lerp(n001, n101, ux)
    let x11 = lerp(n011, n111, ux)

    return lerp(lerp(x00, x10, uy), lerp(x01, x11, uy), uz)
}

/// Normalized 2D value-fBm strictly bounded in [0, 1].
public func fbm2D(
    _ p: SIMD2<Float>,
    octaves: Int = 4,
    lacunarity: Float = 2.02,
    gain: Float = 0.5,
    seed: UInt32 = 1337
) -> Float {
    let count = max(1, octaves)
    var amp: Float = 1.0
    var freq: Float = 1.0
    var sum: Float = 0.0
    var norm: Float = 0.0
    for i in 0..<count {
        sum += amp * valueNoise2D(p * freq, seed: seed &+ UInt32(i) &* 97)
        norm += amp
        freq *= lacunarity
        amp *= gain
    }
    return max(0.0, min(1.0, sum / max(norm, 1e-6)))
}

/// Normalized 3D value-fBm strictly bounded in [0, 1].
public func fbm3D(
    _ p: SIMD3<Float>,
    octaves: Int = 4,
    lacunarity: Float = 2.02,
    gain: Float = 0.5,
    seed: UInt32 = 1337
) -> Float {
    let count = max(1, octaves)
    var amp: Float = 1.0
    var freq: Float = 1.0
    var sum: Float = 0.0
    var norm: Float = 0.0
    for i in 0..<count {
        sum += amp * valueNoise3D(p * freq, seed: seed &+ UInt32(i) &* 97)
        norm += amp
        freq *= lacunarity
        amp *= gain
    }
    return max(0.0, min(1.0, sum / max(norm, 1e-6)))
}

public struct DissolveConfig {
    public var edgeWidth: Float
    public var charWidth: Float
    public var glowCoreHDR: SIMD3<Float>
    public var glowOuterHDR: SIMD3<Float>
    public var charTint: SIMD3<Float>

    public init(
        edgeWidth: Float = 0.08,
        charWidth: Float = 0.04,
        glowCoreHDR: SIMD3<Float> = SIMD3<Float>(12.0, 5.5, 1.4),
        glowOuterHDR: SIMD3<Float> = SIMD3<Float>(5.5, 1.0, 0.08),
        charTint: SIMD3<Float> = SIMD3<Float>(0.07, 0.05, 0.04)
    ) {
        self.edgeWidth = max(0.0, edgeWidth)
        self.charWidth = max(0.0, charWidth)
        self.glowCoreHDR = glowCoreHDR
        self.glowOuterHDR = glowOuterHDR
        self.charTint = charTint
    }
}

public struct DissolveSample {
    public let discarded: Bool
    public let cutThreshold: Float
    public let glowFactor: Float
    public let charFactor: Float
    public let hdrColor: SIMD3<Float>
    public let ldrColor: SIMD3<Float>
}

/// Narkowicz 2015 ACES filmic tone map fit: rolls off HDR embers smoothly without clipping to flat yellow.
public func acesFilmic(_ x: SIMD3<Float>) -> SIMD3<Float> {
    let c = simd_max(x, SIMD3<Float>.zero)
    let a: Float = 2.51
    let b: Float = 0.03
    let cc: Float = 2.43
    let d: Float = 0.59
    let e: Float = 0.14
    let num = c * (a * c + SIMD3<Float>(repeating: b))
    let den = c * (cc * c + SIMD3<Float>(repeating: d)) + SIMD3<Float>(repeating: e)
    return simd_clamp(num / den, SIMD3<Float>.zero, SIMD3<Float>.one)
}

/// Remaps normalized dissolve progress in [0, 1] into an effective cut threshold
/// so progress == 0 has 0% clip and 0% edge glow, while progress == 1 clips 100% of pixels.
public func remappedCutThreshold(progress: Float, edgeWidth: Float, charWidth: Float) -> Float {
    let p = max(0.0, min(1.0, progress))
    let totalBand = max(0.0, edgeWidth) + max(0.0, charWidth)
    return p * (1.0 + totalBand) - totalBand
}

/// Evaluates dissolve clip, HDR glowing cut edge, darkened charred ring, and ACES output.
public func evaluateDissolve(
    noiseValue: Float,
    progress: Float,
    baseColor: SIMD3<Float>,
    config: DissolveConfig
) -> DissolveSample {
    let p = max(0.0, min(1.0, progress))
    let n = max(0.0, min(1.0, noiseValue))
    let cut = remappedCutThreshold(progress: p, edgeWidth: config.edgeWidth, charWidth: config.charWidth)

    // At exact progress == 1.0, guarantee 100% discard including pixels with noise == 1.0.
    if p >= 1.0 || n < cut {
        return DissolveSample(
            discarded: true,
            cutThreshold: cut,
            glowFactor: 0.0,
            charFactor: 0.0,
            hdrColor: .zero,
            ldrColor: .zero
        )
    }

    let distFromCut = n - cut

    // Glow peaks strictly at the cut boundary (distFromCut == 0) and decays to 0 at edgeWidth.
    let glowFactor: Float
    if config.edgeWidth > 1e-6 {
        glowFactor = 1.0 - smoothstep(0.0, config.edgeWidth, distFromCut)
    } else {
        glowFactor = 0.0
    }

    // Charred soot ring sits immediately past the glow band inside the remaining solid material.
    let charFactor: Float
    if config.charWidth > 1e-6 {
        let charStart = config.edgeWidth
        let charEnd = config.edgeWidth + config.charWidth
        let enter = smoothstep(max(0.0, charStart - config.edgeWidth * 0.25), charStart, distFromCut)
        let exit = 1.0 - smoothstep(charStart, charEnd, distFromCut)
        charFactor = enter * exit
    } else {
        charFactor = 0.0
    }

    // Mix base material toward charred soot in the char ring.
    let surface = baseColor + (config.charTint - baseColor) * (charFactor * 0.85)

    // Blend HDR ember gradient from hot inner core (glowFactor -> 1) to orange outer edge.
    let emberColor = config.glowOuterHDR + (config.glowCoreHDR - config.glowOuterHDR) * (glowFactor * glowFactor)
    let hdr = surface * (1.0 - glowFactor * 0.6) + emberColor * glowFactor
    let ldr = acesFilmic(hdr)

    return DissolveSample(
        discarded: false,
        cutThreshold: cut,
        glowFactor: glowFactor,
        charFactor: charFactor,
        hdrColor: hdr,
        ldrColor: ldr
    )
}
