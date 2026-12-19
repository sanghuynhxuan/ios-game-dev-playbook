import Foundation
import simd

/// Deterministic SplitMix64 RNG for kernel/rotation generation.
public struct SSAORng {
    private var state: UInt64
    public init(seed: UInt64) { self.state = seed }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    public mutating func nextFloat01() -> Float {
        Float(nextUInt64() >> 40) / Float(1 << 24)
    }
}

/// Simple pinhole perspective camera in right-handed view space (-Z forward).
public struct ViewCamera {
    public let width: Int
    public let height: Int
    public let fx: Float
    public let fy: Float
    public let cx: Float
    public let cy: Float

    public init(width: Int, height: Int, fovYDegrees: Float = 52.0) {
        self.width = width
        self.height = height
        let fovRad = fovYDegrees * Float.pi / 180.0
        let f = (0.5 * Float(height)) / tan(0.5 * fovRad)
        self.fx = f
        self.fy = f
        self.cx = 0.5 * Float(width)
        self.cy = 0.5 * Float(height)
    }

    /// Projects a view-space point (z < 0 in front of camera) to pixel coordinates (x, y).
    @inline(__always)
    public func project(_ viewPos: SIMD3<Float>) -> SIMD2<Float>? {
        let depth = -viewPos.z
        guard depth > 1e-4 else { return nil }
        let px = cx + (viewPos.x * fx) / depth
        let py = cy - (viewPos.y * fy) / depth
        return SIMD2<Float>(px, py)
    }

    /// Generates a unit primary ray direction in view space for pixel center (x, y).
    @inline(__always)
    public func rayDirection(x: Int, y: Int) -> SIMD3<Float> {
        let dx = (Float(x) + 0.5 - cx) / fx
        let dy = (cy - (Float(y) + 0.5)) / fy
        return simd_normalize(SIMD3<Float>(dx, dy, -1.0))
    }
}

/// CPU G-buffer holding view-space positions, normals, positive linear depths, and albedos.
public struct GBuffer {
    public let width: Int
    public let height: Int
    public let camera: ViewCamera
    public var position: [SIMD3<Float>]
    public var normal: [SIMD3<Float>]
    public var depth: [Float]      // Positive distance along -Z (`-position.z`), 1e6 for sky
    public var albedo: [SIMD3<Float>]
    public var valid: [Bool]

    public init(camera: ViewCamera) {
        self.width = camera.width
        self.height = camera.height
        self.camera = camera
        let n = width * height
        self.position = Array(repeating: SIMD3<Float>(0, 0, -1e6), count: n)
        self.normal = Array(repeating: SIMD3<Float>(0, 0, 1), count: n)
        self.depth = Array(repeating: 1e6, count: n)
        self.albedo = Array(repeating: SIMD3<Float>(0.08, 0.10, 0.14), count: n)
        self.valid = Array(repeating: false, count: n)
    }

    @inline(__always)
    public func index(_ x: Int, _ y: Int) -> Int { y * width + x }
}

/// SSAO kernel, range-check, and bilateral blur configuration.
public struct SSAOConfig {
    public var sampleCount: Int
    public var radius: Float
    public var bias: Float
    public var intensity: Float
    public var enableRangeCheck: Bool
    public var blurSpatialSigma: Float
    public var blurDepthSigma: Float
    public var seed: UInt64

    public init(
        sampleCount: Int = 8,
        radius: Float = 0.55,
        bias: Float = 0.025,
        intensity: Float = 1.45,
        enableRangeCheck: Bool = true,
        blurSpatialSigma: Float = 1.6,
        blurDepthSigma: Float = 0.18,
        seed: UInt64 = 0x55A0_2026
    ) {
        self.sampleCount = max(4, sampleCount)
        self.radius = max(0.02, radius)
        self.bias = max(0.0, bias)
        self.intensity = max(0.1, intensity)
        self.enableRangeCheck = enableRangeCheck
        self.blurSpatialSigma = max(0.25, blurSpatialSigma)
        self.blurDepthSigma = max(0.005, blurDepthSigma)
        self.seed = seed
    }
}

/// CPU reference Screen-Space Ambient Occlusion (SSAO) with low-discrepancy hemisphere kernel,
/// 4x4 tangent rotation tile, range-check halo guard, and 5x5 depth-aware bilateral blur.
public final class SSAOLite {
    public let config: SSAOConfig
    /// Hemisphere sample vectors in tangent space (z > 0, length <= 1, quadratically clustered near origin).
    public let kernel: [SIMD3<Float>]
    /// 4x4 tiled unit tangent rotation vectors in the XY plane (z == 0).
    public let rotationTile: [SIMD3<Float>]

    public init(config: SSAOConfig = SSAOConfig()) {
        self.config = config
        self.kernel = Self.buildHemisphereKernel(count: config.sampleCount)
        self.rotationTile = Self.buildRotationTile4x4(seed: config.seed)
    }

    /// Radical inverse (Van der Corput / Halton sequence) for low-discrepancy sampling.
    private static func halton(_ index: Int, base: Int) -> Float {
        var f: Float = 1.0
        var r: Float = 0.0
        var i = index
        let b = Float(base)
        while i > 0 {
            f /= b
            r += f * Float(i % base)
            i /= base
        }
        return r
    }

    /// Builds a deterministic low-discrepancy hemisphere kernel (z > 0) clustered near the origin
    /// via quadratic scaling: `scale = lerp(0.1, 1.0, (i / N)^2)`.
    public static func buildHemisphereKernel(count: Int) -> [SIMD3<Float>] {
        let n = max(1, count)
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(n)
        let goldenAngle: Float = Float.pi * (3.0 - sqrt(5.0))

        for i in 0..<n {
            // Low-discrepancy hemisphere direction: z strictly > 0.12 to avoid grazing self-occlusion.
            let u = halton(i + 1, base: 2)
            let z = 0.15 + 0.85 * u
            let rXY = sqrt(max(0.0, 1.0 - z * z))
            let theta = Float(i) * goldenAngle + 0.35
            let dir = simd_normalize(SIMD3<Float>(rXY * cos(theta), rXY * sin(theta), z))

            // Quadratic clustering places strictly more samples close to the shaded fragment.
            let t = Float(i) / Float(n)
            let scale = 0.1 + 0.9 * (t * t)
            out.append(dir * scale)
        }
        return out
    }

    /// Builds a 4x4 deterministic rotation tile of unit vectors in the tangent XY plane.
    public static func buildRotationTile4x4(seed: UInt64) -> [SIMD3<Float>] {
        // Stratified angles across [0, 2*pi) shuffled deterministically so every 4x4 block has low aliasing.
        var indices = Array(0..<16)
        var rng = SSAORng(seed: seed)
        for i in stride(from: 15, through: 1, by: -1) {
            let j = Int(rng.nextUInt64() % UInt64(i + 1))
            indices.swapAt(i, j)
        }
        return indices.map { slot in
            let angle = (Float(slot) + 0.5) * (2.0 * Float.pi / 16.0)
            return SIMD3<Float>(cos(angle), sin(angle), 0.0)
        }
    }

    @inline(__always)
    public static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(1.0, max(0.0, (x - edge0) / max(edge1 - edge0, 1e-6)))
        return t * t * (3.0 - 2.0 * t)
    }

    /// Evaluates raw per-pixel SSAO (0 = fully occluded, 1 = fully unoccluded) over a G-buffer.
    public func computeRawAO(gbuffer: GBuffer) -> [Float] {
        let w = gbuffer.width
        let h = gbuffer.height
        let cam = gbuffer.camera
        let radius = config.radius
        let bias = config.bias
        let intensity = config.intensity
        let useRangeCheck = config.enableRangeCheck
        let invSampleCount = 1.0 / Float(kernel.count)

        var ao = Array(repeating: Float(1.0), count: w * h)

        for y in 0..<h {
            let tileRow = (y & 3) * 4
            for x in 0..<w {
                let idx = y * w + x
                guard gbuffer.valid[idx] else { continue }

                let fragPos = gbuffer.position[idx]
                let fragNormal = gbuffer.normal[idx]
                let fragDepth = gbuffer.depth[idx]

                // Per-pixel 4x4 tiled tangent rotation converts banding into high-frequency noise.
                let randVec = rotationTile[tileRow + (x & 3)]
                var tangent = randVec - fragNormal * simd_dot(randVec, fragNormal)
                let tLen = simd_length(tangent)
                if tLen > 1e-4 {
                    tangent /= tLen
                } else {
                    let alt = abs(fragNormal.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
                    tangent = simd_normalize(simd_cross(alt, fragNormal))
                }
                let bitangent = simd_cross(fragNormal, tangent)

                var occlusion: Float = 0.0
                for k in kernel {
                    let offset = tangent * k.x + bitangent * k.y + fragNormal * k.z
                    let samplePos = fragPos + offset * radius
                    let sampleDepth = -samplePos.z
                    guard sampleDepth > 1e-3, let proj = cam.project(samplePos) else { continue }

                    let sx = Int(proj.x)
                    let sy = Int(proj.y)
                    guard sx >= 0 && sx < w && sy >= 0 && sy < h else { continue }

                    let sIdx = sy * w + sx
                    guard gbuffer.valid[sIdx] else { continue }

                    let occluderDepth = gbuffer.depth[sIdx]
                    if occluderDepth + bias < sampleDepth {
                        if useRangeCheck {
                            let dz = max(abs(fragDepth - occluderDepth), 1e-5)
                            let rangeWeight = Self.smoothstep(0.0, 1.0, radius / dz)
                            occlusion += rangeWeight
                        } else {
                            occlusion += 1.0
                        }
                    }
                }

                let raw = 1.0 - (occlusion * invSampleCount) * intensity
                ao[idx] = min(1.0, max(0.0, raw))
            }
        }
        return ao
    }

    /// 5x5 depth-aware bilateral blur that smooths 4x4 rotation noise while preserving sharp edges.
    public func bilateralBlur5x5(rawAO: [Float], gbuffer: GBuffer) -> [Float] {
        let w = gbuffer.width
        let h = gbuffer.height
        let invTwoSpatialSq = 1.0 / (2.0 * config.blurSpatialSigma * config.blurSpatialSigma)
        let invDepthSigma = 1.0 / config.blurDepthSigma

        // Precompute 5x5 spatial Gaussian kernel weights.
        var spatialW = [Float](repeating: 0, count: 25)
        for dy in -2...2 {
            for dx in -2...2 {
                let r2 = Float(dx * dx + dy * dy)
                spatialW[(dy + 2) * 5 + (dx + 2)] = exp(-r2 * invTwoSpatialSq)
            }
        }

        var blurred = Array(repeating: Float(1.0), count: w * h)

        for y in 0..<h {
            for x in 0..<w {
                let cIdx = y * w + x
                guard gbuffer.valid[cIdx] else { continue }

                let centerDepth = gbuffer.depth[cIdx]
                let centerNormal = gbuffer.normal[cIdx]
                var sumAO: Float = 0.0
                var sumW: Float = 0.0

                for dy in -2...2 {
                    let ny = y + dy
                    if ny < 0 || ny >= h { continue }
                    let rowBase = ny * w
                    let kRow = (dy + 2) * 5
                    for dx in -2...2 {
                        let nx = x + dx
                        if nx < 0 || nx >= w { continue }
                        let nIdx = rowBase + nx
                        guard gbuffer.valid[nIdx] else { continue }

                        let depthDiff = abs(gbuffer.depth[nIdx] - centerDepth) * invDepthSigma
                        let depthWeight = exp(-(depthDiff * depthDiff))
                        // Subtle normal affinity keeps 90-deg corner walls from smearing into each other.
                        let normalWeight = max(0.05, simd_dot(centerNormal, gbuffer.normal[nIdx]))
                        let weight = spatialW[kRow + (dx + 2)] * depthWeight * normalWeight

                        sumAO += rawAO[nIdx] * weight
                        sumW += weight
                    }
                }
                blurred[cIdx] = sumW > 1e-6 ? (sumAO / sumW) : rawAO[cIdx]
            }
        }
        return blurred
    }
}

// MARK: - Minimal Analytic Scene Raycaster for Tests & Visual Verification

public enum AnalyticPrimitive {
    /// Infinite plane defined by point `p0` and outward unit normal `n`.
    case plane(point: SIMD3<Float>, normal: SIMD3<Float>, albedo: SIMD3<Float>)
    /// Sphere in view space.
    case sphere(center: SIMD3<Float>, radius: Float, albedo: SIMD3<Float>)
    /// Axis-aligned box in view space.
    case box(minCorner: SIMD3<Float>, maxCorner: SIMD3<Float>, albedo: SIMD3<Float>)
}

public func renderAnalyticGBuffer(camera: ViewCamera, primitives: [AnalyticPrimitive]) -> GBuffer {
    var gb = GBuffer(camera: camera)
    let w = camera.width
    let h = camera.height

    for y in 0..<h {
        for x in 0..<w {
            let dir = camera.rayDirection(x: x, y: y)
            var bestT: Float = 1e6
            var bestNormal = SIMD3<Float>(0, 0, 1)
            var bestAlbedo = SIMD3<Float>(0.5, 0.5, 0.5)
            var hit = false

            for prim in primitives {
                switch prim {
                case .plane(let p0, let n, let alb):
                    let denom = simd_dot(dir, n)
                    if denom < -1e-5 {
                        let t = simd_dot(p0, n) / denom
                        if t > 0.05 && t < bestT {
                            bestT = t
                            bestNormal = n
                            bestAlbedo = alb
                            hit = true
                        }
                    }

                case .sphere(let center, let rad, let alb):
                    let oc = -center // origin is (0,0,0) in view space
                    let b = simd_dot(oc, dir)
                    let c = simd_dot(oc, oc) - rad * rad
                    let disc = b * b - c
                    if disc > 0 {
                        let t = -b - sqrt(disc)
                        if t > 0.05 && t < bestT {
                            bestT = t
                            let pos = dir * t
                            bestNormal = simd_normalize(pos - center)
                            bestAlbedo = alb
                            hit = true
                        }
                    }

                case .box(let bMin, let bMax, let alb):
                    let invDir = SIMD3<Float>(
                        abs(dir.x) > 1e-6 ? 1.0 / dir.x : 1e9,
                        abs(dir.y) > 1e-6 ? 1.0 / dir.y : 1e9,
                        abs(dir.z) > 1e-6 ? 1.0 / dir.z : 1e9
                    )
                    let t1 = bMin * invDir
                    let t2 = bMax * invDir
                    let tMinV = simd_min(t1, t2)
                    let tMaxV = simd_max(t1, t2)
                    let tNear = max(max(tMinV.x, tMinV.y), tMinV.z)
                    let tFar = min(min(tMaxV.x, tMaxV.y), tMaxV.z)
                    if tFar >= max(tNear, 0.05) && tNear < bestT {
                        bestT = tNear
                        let pos = dir * tNear
                        let eps: Float = 1e-3
                        if abs(pos.x - bMin.x) < eps { bestNormal = SIMD3<Float>(-1, 0, 0) }
                        else if abs(pos.x - bMax.x) < eps { bestNormal = SIMD3<Float>(1, 0, 0) }
                        else if abs(pos.y - bMin.y) < eps { bestNormal = SIMD3<Float>(0, -1, 0) }
                        else if abs(pos.y - bMax.y) < eps { bestNormal = SIMD3<Float>(0, 1, 0) }
                        else if abs(pos.z - bMin.z) < eps { bestNormal = SIMD3<Float>(0, 0, -1) }
                        else { bestNormal = SIMD3<Float>(0, 0, 1) }
                        bestAlbedo = alb
                        hit = true
                    }
                }
            }

            if hit {
                let idx = y * w + x
                let pos = dir * bestT
                gb.position[idx] = pos
                gb.normal[idx] = bestNormal
                gb.depth[idx] = -pos.z
                gb.albedo[idx] = bestAlbedo
                gb.valid[idx] = true
            }
        }
    }
    return gb
}
