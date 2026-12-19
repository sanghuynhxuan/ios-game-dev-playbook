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

public struct WaveComponent {
    public var direction: SIMD2<Float>
    public var amplitude: Float
    public var wavelength: Float
    public var steepness: Float
    public var speedScale: Float

    public init(
        direction: SIMD2<Float>,
        amplitude: Float,
        wavelength: Float,
        steepness: Float,
        speedScale: Float = 1.0
    ) {
        let len = simd_length(direction)
        self.direction = len > 1e-6 ? direction / len : SIMD2<Float>(1, 0)
        self.amplitude = max(0.0, amplitude)
        self.wavelength = max(0.05, wavelength)
        self.steepness = max(0.0, steepness)
        self.speedScale = speedScale
    }

    public var waveNumber: Float {
        (2.0 * Float.pi) / wavelength
    }

    /// Deep-water gravity dispersion angular frequency: omega = sqrt(g * k).
    public var angularFrequency: Float {
        sqrt(9.81 * waveNumber) * speedScale
    }
}

public struct WaterConfig {
    public var waves: [WaveComponent]
    public var absorptionRGB: SIMD3<Float>
    public var shallowTint: SIMD3<Float>
    public var deepColor: SIMD3<Float>
    public var f0: Float
    public var foamDepth: Float
    public var sunShininess: Float
    public var sunIntensity: Float

    public init(
        waves: [WaveComponent] = WaterConfig.defaultWaves(),
        absorptionRGB: SIMD3<Float> = SIMD3<Float>(0.45, 0.12, 0.05),
        shallowTint: SIMD3<Float> = SIMD3<Float>(0.08, 0.56, 0.62),
        deepColor: SIMD3<Float> = SIMD3<Float>(0.02, 0.09, 0.22),
        f0: Float = 0.02,
        foamDepth: Float = 0.65,
        sunShininess: Float = 180.0,
        sunIntensity: Float = 4.2
    ) {
        self.waves = clampWaveSteepness(waves, maxSum: 0.92)
        self.absorptionRGB = absorptionRGB
        self.shallowTint = shallowTint
        self.deepColor = deepColor
        self.f0 = f0
        self.foamDepth = max(0.01, foamDepth)
        self.sunShininess = sunShininess
        self.sunIntensity = sunIntensity
    }

    /// Four non-collinear directional waves with total steepness 0.72 (< 1.0 to avoid loops).
    public static func defaultWaves() -> [WaveComponent] {
        [
            WaveComponent(direction: SIMD2<Float>( 0.88,  0.47), amplitude: 0.14, wavelength: 7.5, steepness: 0.24, speedScale: 1.0),
            WaveComponent(direction: SIMD2<Float>( 0.35,  0.94), amplitude: 0.09, wavelength: 4.3, steepness: 0.20, speedScale: 1.05),
            WaveComponent(direction: SIMD2<Float>(-0.42,  0.91), amplitude: 0.05, wavelength: 2.6, steepness: 0.16, speedScale: 1.1),
            WaveComponent(direction: SIMD2<Float>( 0.78, -0.62), amplitude: 0.025, wavelength: 1.4, steepness: 0.12, speedScale: 1.15),
        ]
    }
}

public func totalSteepness(_ waves: [WaveComponent]) -> Float {
    waves.reduce(0.0) { $0 + $1.steepness }
}

/// Scales wave steepnesses down uniformly if their sum exceeds `maxSum` (must be <= 1.0)
/// so horizontal Gerstner displacement never folds back on itself.
public func clampWaveSteepness(_ waves: [WaveComponent], maxSum: Float = 0.95) -> [WaveComponent] {
    let limit = max(0.0, min(0.99, maxSum))
    let sum = totalSteepness(waves)
    if sum <= limit || sum <= 1e-6 {
        return waves
    }
    let scale = limit / sum
    return waves.map { w in
        var copy = w
        copy.steepness *= scale
        return copy
    }
}

public struct GerstnerSurfaceSample {
    public let position: SIMD3<Float>
    public let normal: SIMD3<Float>
    public let dPdx: SIMD3<Float>
    public let dPdz: SIMD3<Float>
}

/// Evaluates 4-wave (or N-wave) Gerstner displacement and exact analytic partial derivatives + normal.
public func evaluateGerstnerSurface(
    restXZ: SIMD2<Float>,
    time: Float,
    waves: [WaveComponent]
) -> GerstnerSurfaceSample {
    var pos = SIMD3<Float>(restXZ.x, 0.0, restXZ.y)
    var dPdx = SIMD3<Float>(1.0, 0.0, 0.0)
    var dPdz = SIMD3<Float>(0.0, 0.0, 1.0)

    for w in waves {
        if w.amplitude <= 1e-7 { continue }
        let k = w.waveNumber
        let omega = w.angularFrequency
        let phase = k * (w.direction.x * restXZ.x + w.direction.y * restXZ.y) - omega * time
        let s = sin(phase)
        let c = cos(phase)

        // Horizontal displacement amplitude = steepness / k so derivative term is exactly steepness.
        let horiz = (w.steepness / k) * c
        pos.x += w.direction.x * horiz
        pos.y += w.amplitude * s
        pos.z += w.direction.y * horiz

        let dx2 = w.direction.x * w.direction.x
        let dz2 = w.direction.y * w.direction.y
        let dxdz = w.direction.x * w.direction.y

        dPdx.x -= w.steepness * dx2 * s
        dPdx.y += k * w.amplitude * w.direction.x * c
        dPdx.z -= w.steepness * dxdz * s

        dPdz.x -= w.steepness * dxdz * s
        dPdz.y += k * w.amplitude * w.direction.y * c
        dPdz.z -= w.steepness * dz2 * s
    }

    // In Y-up right-handed coordinates, cross(dPdz, dPdx) points toward +Y.
    let normal = simd_normalize(simd_cross(dPdz, dPdx))
    return GerstnerSurfaceSample(position: pos, normal: normal, dPdx: dPdx, dPdz: dPdz)
}

/// Pure vertical multi-wave height field + analytic normal from exact dh/dx, dh/dz partial sums.
public func evaluateHeightFieldWave(
    xz: SIMD2<Float>,
    time: Float,
    waves: [WaveComponent]
) -> (height: Float, normal: SIMD3<Float>) {
    var h: Float = 0.0
    var dhdx: Float = 0.0
    var dhdz: Float = 0.0
    for w in waves {
        if w.amplitude <= 1e-7 { continue }
        let k = w.waveNumber
        let omega = w.angularFrequency
        let phase = k * (w.direction.x * xz.x + w.direction.y * xz.y) - omega * time
        h += w.amplitude * sin(phase)
        let slope = k * w.amplitude * cos(phase)
        dhdx += slope * w.direction.x
        dhdz += slope * w.direction.y
    }
    let normal = simd_normalize(SIMD3<Float>(-dhdx, 1.0, -dhdz))
    return (h, normal)
}

/// Beer-Lambert exponential depth transmittance: T = exp(-depth * absorptionRGB).
public func beerLambertTransmittance(depth: Float, absorptionRGB: SIMD3<Float>) -> SIMD3<Float> {
    let d = max(0.0, depth)
    return SIMD3<Float>(
        exp(-d * absorptionRGB.x),
        exp(-d * absorptionRGB.y),
        exp(-d * absorptionRGB.z)
    )
}

/// Schlick Fresnel approximation: F0 + (1 - F0) * (1 - cosTheta)^5 (F0 ~ 0.02 for water).
public func schlickFresnel(cosTheta: Float, f0: Float = 0.02) -> Float {
    let c = max(0.0, min(1.0, cosTheta))
    let oneMinus = 1.0 - c
    let pow5 = oneMinus * oneMinus * oneMinus * oneMinus * oneMinus
    return f0 + (1.0 - f0) * pow5
}

@inline(__always)
private func hash2D(_ ix: Int32, _ iz: Int32, _ seed: UInt32) -> Float {
    var h = UInt32(bitPattern: ix) &* 374761393
    h &+= UInt32(bitPattern: iz) &* 668265263
    h ^= seed &* 1274126177
    h = (h ^ (h >> 13)) &* 1274126177
    h ^= (h >> 16)
    return Float(h & 0x00FFFFFF) / Float(0x00FFFFFF)
}

public func foamNoise2D(_ p: SIMD2<Float>, seed: UInt32 = 409) -> Float {
    let fx = floor(p.x)
    let fz = floor(p.y)
    let ix = Int32(fx)
    let iz = Int32(fz)
    let tx = p.x - fx
    let tz = p.y - fz
    let ux = tx * tx * (3.0 - 2.0 * tx)
    let uz = tz * tz * (3.0 - 2.0 * tz)
    let a = hash2D(ix, iz, seed)
    let b = hash2D(ix + 1, iz, seed)
    let c = hash2D(ix, iz + 1, seed)
    let d = hash2D(ix + 1, iz + 1, seed)
    return (a + (b - a) * ux) * (1.0 - uz) + (c + (d - c) * ux) * uz
}

/// Shoreline depth-fade foam mask modulated by procedural noise and animated shore ripples.
public func shorelineFoamMask(
    depth: Float,
    xz: SIMD2<Float>,
    time: Float,
    config: WaterConfig
) -> Float {
    if depth <= 0.0 {
        return 1.0
    }
    if depth >= config.foamDepth {
        return 0.0
    }
    let proximity = 1.0 - smoothstep(0.0, config.foamDepth, depth)
    let drift = xz * 2.4 + SIMD2<Float>(time * 0.35, -time * 0.25)
    let n1 = foamNoise2D(drift, seed: 409)
    let n2 = foamNoise2D(drift * 2.15 + SIMD2<Float>(3.1, -1.7), seed: 821)
    let noise = n1 * 0.65 + n2 * 0.35
    let shoreBand = 0.5 + 0.5 * sin(depth * 14.0 - time * 2.8 + noise * 2.5)
    let cutoff = smoothstep(0.28, 0.72, proximity * 0.95 + noise * 0.35 + shoreBand * 0.22 - 0.15)
    return max(0.0, min(1.0, cutoff * smoothstep(0.0, 0.25, proximity)))
}

/// Blinn-Phong sun glitter specular highlight over wave normals.
public func sunGlitterSpecular(
    normal: SIMD3<Float>,
    viewDir: SIMD3<Float>,
    sunDir: SIMD3<Float>,
    shininess: Float,
    intensity: Float
) -> Float {
    let n = simd_normalize(normal)
    let v = simd_normalize(viewDir)
    let l = simd_normalize(sunDir)
    if simd_dot(n, l) <= 0.0 {
        return 0.0
    }
    let halfVec = simd_normalize(v + l)
    let ndoth = max(0.0, simd_dot(n, halfVec))
    return pow(ndoth, shininess) * intensity
}

/// Advances water clock cleanly over explicit `dt` and evaluates full shaded surface RGB.
public func shadeWaterPoint(
    xz: SIMD2<Float>,
    depth: Float,
    time: Float,
    viewDir: SIMD3<Float>,
    sunDir: SIMD3<Float>,
    seabedColor: SIMD3<Float>,
    skyColor: SIMD3<Float>,
    sunColor: SIMD3<Float>,
    config: WaterConfig
) -> SIMD3<Float> {
    let wave = evaluateGerstnerSurface(restXZ: xz, time: time, waves: config.waves)
    let n = wave.normal
    let v = simd_normalize(viewDir)

    let transmittance = beerLambertTransmittance(depth: depth, absorptionRGB: config.absorptionRGB)
    let waterScatter = config.deepColor + (config.shallowTint - config.deepColor) * transmittance.y
    let refracted = seabedColor * transmittance + waterScatter * (SIMD3<Float>.one - transmittance)

    let fresnel = schlickFresnel(cosTheta: max(0.0, simd_dot(n, v)), f0: config.f0)
    var color = refracted + (skyColor - refracted) * fresnel

    let spec = sunGlitterSpecular(
        normal: n,
        viewDir: v,
        sunDir: sunDir,
        shininess: config.sunShininess,
        intensity: config.sunIntensity
    )
    color += sunColor * spec

    let foam = shorelineFoamMask(depth: depth, xz: xz, time: time, config: config)
    let foamColor = SIMD3<Float>(0.94, 0.96, 0.98)
    color = color + (foamColor - color) * foam
    return color
}
