import Foundation
import simd

/// Deterministic 64-bit SplitMix64 generator for reproducible tests and jitter.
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

public struct ToonConfig {
    public var bands: Int
    public var softness: Float
    public var shadowColor: SIMD3<Float>
    public var rimColor: SIMD3<Float>
    public var rimPower: Float
    public var rimThreshold: Float
    public var rimSoftness: Float
    public var rimLightGating: Float

    public init(
        bands: Int = 3,
        softness: Float = 0.04,
        shadowColor: SIMD3<Float> = SIMD3<Float>(0.22, 0.26, 0.40),
        rimColor: SIMD3<Float> = SIMD3<Float>(0.92, 0.96, 1.00),
        rimPower: Float = 3.0,
        rimThreshold: Float = 0.45,
        rimSoftness: Float = 0.14,
        rimLightGating: Float = 0.75
    ) {
        self.bands = max(2, bands)
        self.softness = max(0.0, softness)
        self.shadowColor = shadowColor
        self.rimColor = rimColor
        self.rimPower = rimPower
        self.rimThreshold = rimThreshold
        self.rimSoftness = max(0.0, rimSoftness)
        self.rimLightGating = max(0.0, min(1.0, rimLightGating))
    }
}

/// Quantizes diffuse N.L into `bands` discrete toon steps (hard when softness == 0,
/// smoothstep-blended when softness > 0).
public func quantizeToonDiffuse(ndotl: Float, bands: Int, softness: Float) -> Float {
    let n = max(2, bands)
    let clamped = max(0.0, min(1.0, ndotl))
    let halfSoft = max(0.0, softness) * 0.5
    var sum: Float = 0.0
    for k in 1..<n {
        let threshold = Float(k) / Float(n)
        if halfSoft <= 1e-6 {
            sum += clamped >= threshold ? 1.0 : 0.0
        } else {
            sum += smoothstep(threshold - halfSoft, threshold + halfSoft, clamped)
        }
    }
    return sum / Float(n - 1)
}

/// Evaluates grazing-angle Fresnel rim highlight, optionally gated by light direction N.L.
public func evaluateFresnelRim(
    normal: SIMD3<Float>,
    viewDir: SIMD3<Float>,
    lightDir: SIMD3<Float>,
    config: ToonConfig
) -> Float {
    let n = simd_normalize(normal)
    let v = simd_normalize(viewDir)
    let l = simd_normalize(lightDir)

    let ndotv = max(0.0, min(1.0, simd_dot(n, v)))
    let fresnel = pow(1.0 - ndotv, config.rimPower)
    let halfSoft = config.rimSoftness * 0.5
    let rimBand = smoothstep(config.rimThreshold - halfSoft, config.rimThreshold + halfSoft, fresnel)

    let ndotl = simd_dot(n, l)
    let lightFactor = smoothstep(-0.15, 0.35, ndotl)
    let gate = (1.0 - config.rimLightGating) + config.rimLightGating * lightFactor
    return rimBand * gate
}

/// Full cel-shaded surface evaluation combining quantized diffuse and Fresnel rim.
public func shadeToonSurface(
    albedo: SIMD3<Float>,
    normal: SIMD3<Float>,
    viewDir: SIMD3<Float>,
    lightDir: SIMD3<Float>,
    config: ToonConfig
) -> SIMD3<Float> {
    let n = simd_normalize(normal)
    let l = simd_normalize(lightDir)
    let ndotl = simd_dot(n, l)
    let band = quantizeToonDiffuse(ndotl: ndotl, bands: config.bands, softness: config.softness)
    let shadowTint = config.shadowColor * albedo
    let lit = shadowTint + (albedo - shadowTint) * band
    let rim = evaluateFresnelRim(normal: n, viewDir: viewDir, lightDir: l, config: config)
    return lit + config.rimColor * rim * 0.65
}

private struct QuantizedPositionKey: Hashable {
    let x: Int
    let y: Int
    let z: Int
}

/// Computes area-weighted averaged smooth normals welded by spatial position.
/// Essential for inverted-hull outlines on hard-edged meshes (such as cubes) so corners do not crack apart.
public func computeAveragedSmoothNormals(
    positions: [SIMD3<Float>],
    indices: [UInt32],
    weldEpsilon: Float = 1e-4
) -> [SIMD3<Float>] {
    let invEps = 1.0 / max(weldEpsilon, 1e-6)
    var accum: [QuantizedPositionKey: SIMD3<Float>] = [:]
    accum.reserveCapacity(positions.count)

    func keyFor(_ p: SIMD3<Float>) -> QuantizedPositionKey {
        QuantizedPositionKey(
            x: Int((p.x * invEps).rounded()),
            y: Int((p.y * invEps).rounded()),
            z: Int((p.z * invEps).rounded())
        )
    }

    var tri = 0
    while tri + 2 < indices.count {
        let i0 = Int(indices[tri])
        let i1 = Int(indices[tri + 1])
        let i2 = Int(indices[tri + 2])
        let p0 = positions[i0]
        let p1 = positions[i1]
        let p2 = positions[i2]
        let faceNormal = simd_cross(p1 - p0, p2 - p0)
        for p in [p0, p1, p2] {
            let k = keyFor(p)
            accum[k, default: .zero] += faceNormal
        }
        tri += 3
    }

    return positions.map { p in
        let sum = accum[keyFor(p)] ?? SIMD3<Float>(0, 1, 0)
        let len = simd_length(sum)
        return len > 1e-6 ? sum / len : SIMD3<Float>(0, 1, 0)
    }
}

/// Computes world-space extrusion distance for an inverted-hull outline so screen-space line width
/// stays constant across camera distances, clamped to safe min/max world widths.
public func distanceScaledHullWidth(
    distance: Float,
    tanHalfFovY: Float,
    viewportHeight: Float,
    targetPixels: Float,
    minWorldWidth: Float = 0.002,
    maxWorldWidth: Float = 0.25
) -> Float {
    let safeDist = max(0.001, distance)
    let worldPerPixel = (2.0 * safeDist * tanHalfFovY) / max(1.0, viewportHeight)
    let rawWidth = worldPerPixel * targetPixels
    return max(minWorldWidth, min(maxWorldWidth, rawWidth))
}

/// Extrudes a vertex along its smooth normal by a distance-scaled outline thickness.
public func extrudeInvertedHullVertex(
    position: SIMD3<Float>,
    smoothNormal: SIMD3<Float>,
    cameraPosition: SIMD3<Float>,
    tanHalfFovY: Float,
    viewportHeight: Float,
    targetPixels: Float,
    minWorldWidth: Float = 0.002,
    maxWorldWidth: Float = 0.25
) -> SIMD3<Float> {
    let dist = simd_length(position - cameraPosition)
    let width = distanceScaledHullWidth(
        distance: dist,
        tanHalfFovY: tanHalfFovY,
        viewportHeight: viewportHeight,
        targetPixels: targetPixels,
        minWorldWidth: minWorldWidth,
        maxWorldWidth: maxWorldWidth
    )
    return position + simd_normalize(smoothNormal) * width
}

/// Projects a world-space width at a given depth back into screen pixels for verification.
public func projectedScreenPixels(
    worldWidth: Float,
    distance: Float,
    tanHalfFovY: Float,
    viewportHeight: Float
) -> Float {
    let worldPerPixel = (2.0 * max(1e-5, distance) * tanHalfFovY) / max(1.0, viewportHeight)
    return worldWidth / worldPerPixel
}

/// Minimal G-Buffer holding linear depth and view-space unit normals for screen-space edge detection.
public struct GBuffer {
    public let width: Int
    public let height: Int
    public var depth: [Float]
    public var normal: [SIMD3<Float>]

    public init(width: Int, height: Int, fillDepth: Float = 10.0, fillNormal: SIMD3<Float> = SIMD3<Float>(0, 0, 1)) {
        self.width = width
        self.height = height
        self.depth = Array(repeating: fillDepth, count: width * height)
        self.normal = Array(repeating: fillNormal, count: width * height)
    }

    @inline(__always)
    public func clampedIndex(_ x: Int, _ y: Int) -> Int {
        let cx = max(0, min(width - 1, x))
        let cy = max(0, min(height - 1, y))
        return cy * width + cx
    }
}

public struct SobelSample {
    public let depthEdge: Float
    public let normalEdge: Float
    public let mask: Float
}

/// 3x3 Sobel operator over linear depth (relative to center depth) and normal vectors.
public func sobelEdge(
    gbuffer: GBuffer,
    x: Int,
    y: Int,
    depthThreshold: Float = 0.15,
    normalThreshold: Float = 0.65,
    softness: Float = 0.10
) -> SobelSample {
    let kx: [[Float]] = [
        [-1, 0, 1],
        [-2, 0, 2],
        [-1, 0, 1]
    ]
    let ky: [[Float]] = [
        [-1, -2, -1],
        [ 0,  0,  0],
        [ 1,  2,  1]
    ]

    let centerIdx = gbuffer.clampedIndex(x, y)
    let centerDepth = max(gbuffer.depth[centerIdx], 1e-4)

    var gxD: Float = 0
    var gyD: Float = 0
    var gxN = SIMD3<Float>.zero
    var gyN = SIMD3<Float>.zero

    for dy in -1...1 {
        for dx in -1...1 {
            let idx = gbuffer.clampedIndex(x + dx, y + dy)
            let wx = kx[dy + 1][dx + 1]
            let wy = ky[dy + 1][dx + 1]
            let d = gbuffer.depth[idx]
            let n = gbuffer.normal[idx]
            gxD += d * wx
            gyD += d * wy
            gxN += n * wx
            gyN += n * wy
        }
    }

    let depthEdge = sqrt(gxD * gxD + gyD * gyD) / centerDepth
    let normalEdge = sqrt(simd_length_squared(gxN) + simd_length_squared(gyN))

    let halfSoft = max(0.0, softness) * 0.5
    let dMask = smoothstep(depthThreshold - halfSoft, depthThreshold + halfSoft, depthEdge)
    let nMask = smoothstep(normalThreshold - halfSoft, normalThreshold + halfSoft, normalEdge)
    return SobelSample(depthEdge: depthEdge, normalEdge: normalEdge, mask: max(dMask, nMask))
}

/// Builds a 24-vertex hard-edged unit cube (4 distinct vertices per face, flat face normals)
/// to test inverted-hull corner cracking vs averaged smooth normals.
public func makeHardEdgedUnitCube() -> (positions: [SIMD3<Float>], flatNormals: [SIMD3<Float>], indices: [UInt32]) {
    let h: Float = 0.5
    let faces: [(normal: SIMD3<Float>, verts: [SIMD3<Float>])] = [
        (SIMD3( 0,  0,  1), [SIMD3(-h,-h, h), SIMD3( h,-h, h), SIMD3( h, h, h), SIMD3(-h, h, h)]),
        (SIMD3( 0,  0, -1), [SIMD3( h,-h,-h), SIMD3(-h,-h,-h), SIMD3(-h, h,-h), SIMD3( h, h,-h)]),
        (SIMD3( 1,  0,  0), [SIMD3( h,-h, h), SIMD3( h,-h,-h), SIMD3( h, h,-h), SIMD3( h, h, h)]),
        (SIMD3(-1,  0,  0), [SIMD3(-h,-h,-h), SIMD3(-h,-h, h), SIMD3(-h, h, h), SIMD3(-h, h,-h)]),
        (SIMD3( 0,  1,  0), [SIMD3(-h, h, h), SIMD3( h, h, h), SIMD3( h, h,-h), SIMD3(-h, h,-h)]),
        (SIMD3( 0, -1,  0), [SIMD3(-h,-h,-h), SIMD3( h,-h,-h), SIMD3( h,-h, h), SIMD3(-h,-h, h)]),
    ]
    var positions: [SIMD3<Float>] = []
    var flatNormals: [SIMD3<Float>] = []
    var indices: [UInt32] = []
    for f in faces {
        let base = UInt32(positions.count)
        for v in f.verts {
            positions.append(v)
            flatNormals.append(f.normal)
        }
        indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
    }
    return (positions, flatNormals, indices)
}
