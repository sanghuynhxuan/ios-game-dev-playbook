import Foundation
import simd

/// A timed anchor sample stored in the fixed-capacity trail ring buffer.
public struct TrailPoint {
    public var position: SIMD3<Float>
    public var age: Float
    public var widthScale: Float

    public init(position: SIMD3<Float>, age: Float = 0, widthScale: Float = 1) {
        self.position = position
        self.age = age
        self.widthScale = widthScale
    }
}

/// Configuration for ribbon emission, fading, and corner clamping.
public struct TrailConfig {
    /// Fixed ring buffer capacity (maximum active anchor points).
    public var capacity: Int
    /// Minimum Euclidean distance required to accept a new anchor point.
    public var minSegmentDistance: Float
    /// Lifetime in seconds before an anchor expires and is dropped.
    public var maxLifetime: Float
    /// Full ribbon width at the head (newest point) before taper.
    public var baseWidth: Float
    /// Minimum width multiplier at the tail (oldest point).
    public var tailWidthRatio: Float
    /// Exponent controlling width taper curve (1.0 = linear, >1.0 = sharper taper).
    public var widthTaperExponent: Float
    /// Exponent controlling alpha fade curve (1.0 = linear).
    public var alphaFadeExponent: Float
    /// Maximum miter extension ratio relative to half-width at sharp corners.
    public var maxMiterLimit: Float
    /// When false, disables miter clamping (useful for comparing corner spikes).
    public var clampMiter: Bool
    /// Fallback up direction when ribbon tangent aligns with the camera view ray.
    public var fallbackUp: SIMD3<Float>

    public init(
        capacity: Int = 64,
        minSegmentDistance: Float = 0.05,
        maxLifetime: Float = 0.45,
        baseWidth: Float = 0.30,
        tailWidthRatio: Float = 0.05,
        widthTaperExponent: Float = 1.0,
        alphaFadeExponent: Float = 1.0,
        maxMiterLimit: Float = 1.6,
        clampMiter: Bool = true,
        fallbackUp: SIMD3<Float> = SIMD3<Float>(0, 1, 0)
    ) {
        self.capacity = max(2, capacity)
        self.minSegmentDistance = max(0, minSegmentDistance)
        self.maxLifetime = max(0.001, maxLifetime)
        self.baseWidth = max(0.0001, baseWidth)
        self.tailWidthRatio = max(0, min(1, tailWidthRatio))
        self.widthTaperExponent = max(0.1, widthTaperExponent)
        self.alphaFadeExponent = max(0.1, alphaFadeExponent)
        self.maxMiterLimit = max(1.0, maxMiterLimit)
        self.clampMiter = clampMiter
        self.fallbackUp = simd_length_squared(fallbackUp) > 1e-6
            ? simd_normalize(fallbackUp)
            : SIMD3<Float>(0, 1, 0)
    }
}

/// GPU-ready ribbon vertex with world position, arc-length UV, and opacity.
public struct RibbonVertex {
    public var position: SIMD3<Float>
    public var uv: SIMD2<Float>
    public var alpha: Float

    public init(position: SIMD3<Float>, uv: SIMD2<Float>, alpha: Float) {
        self.position = position
        self.uv = uv
        self.alpha = alpha
    }
}

/// Indexed triangle strip output ready to upload to a vertex/index buffer.
public struct RibbonMesh {
    public var vertices: [RibbonVertex]
    public var indices: [UInt32]

    public var triangleCount: Int { indices.count / 3 }

    public init(vertices: [RibbonVertex] = [], indices: [UInt32] = []) {
        self.vertices = vertices
        self.indices = indices
    }
}

/// Fixed-capacity ring-buffered trail and ribbon mesh generator.
/// Stores points oldest-to-newest logically without heap churn during emission.
public final class TrailRibbon {
    public var config: TrailConfig

    private var ring: [TrailPoint]
    private var headIndex: Int = 0   // Index of oldest active point
    private var activeCount: Int = 0

    // Scratch buffers reused across rebuilds to avoid per-frame allocations.
    private var orderedPoints: [TrailPoint] = []
    private var arcLengths: [Float] = []
    private var segDirs: [SIMD3<Float>] = []
    private var tangents: [SIMD3<Float>] = []

    public var count: Int { activeCount }

    public init(config: TrailConfig = TrailConfig()) {
        self.config = config
        let cap = config.capacity
        self.ring = Array(repeating: TrailPoint(position: .zero), count: cap)
        self.orderedPoints.reserveCapacity(cap)
        self.arcLengths.reserveCapacity(cap)
        self.segDirs.reserveCapacity(cap)
        self.tangents.reserveCapacity(cap)
    }

    public func clear() {
        headIndex = 0
        activeCount = 0
    }

    /// Returns logical point at index `i` where `0` is oldest (tail) and `count - 1` is newest (head).
    public func point(at logicalIndex: Int) -> TrailPoint {
        precondition(logicalIndex >= 0 && logicalIndex < activeCount, "Index out of range")
        let idx = (headIndex + logicalIndex) % ring.count
        return ring[idx]
    }

    /// Emits a new anchor point if it satisfies the minimum distance threshold from the newest anchor.
    /// Returns true if the point was accepted into the ring buffer.
    @discardableResult
    public func emit(position: SIMD3<Float>, widthScale: Float = 1.0) -> Bool {
        if activeCount > 0 {
            let newestIdx = (headIndex + activeCount - 1) % ring.count
            let delta = position - ring[newestIdx].position
            if simd_length_squared(delta) < config.minSegmentDistance * config.minSegmentDistance {
                return false
            }
        }
        let sample = TrailPoint(position: position, age: 0, widthScale: max(0, widthScale))
        if activeCount < ring.count {
            let writeIdx = (headIndex + activeCount) % ring.count
            ring[writeIdx] = sample
            activeCount += 1
        } else {
            // Ring is full: overwrite oldest slot and advance headIndex.
            ring[headIndex] = sample
            headIndex = (headIndex + 1) % ring.count
        }
        return true
    }

    /// Advances age of all active points by `dt` and drops expired points in FIFO ring order.
    public func step(dt: Float) {
        guard dt > 0, activeCount > 0 else { return }
        for i in 0..<activeCount {
            let idx = (headIndex + i) % ring.count
            ring[idx].age += dt
        }
        while activeCount > 0 && ring[headIndex].age >= config.maxLifetime {
            headIndex = (headIndex + 1) % ring.count
            activeCount -= 1
        }
    }

    /// Builds a camera-facing indexed triangle ribbon mesh into the provided `RibbonMesh` buffer.
    public func buildMesh(cameraPosition: SIMD3<Float>, into mesh: inout RibbonMesh) {
        mesh.vertices.removeAll(keepingCapacity: true)
        mesh.indices.removeAll(keepingCapacity: true)

        guard activeCount >= 2 else { return }

        let n = activeCount
        orderedPoints.removeAll(keepingCapacity: true)
        arcLengths.removeAll(keepingCapacity: true)
        tangents.removeAll(keepingCapacity: true)

        // 1. Copy ring in logical order: 0 = tail (oldest), n - 1 = head (newest).
        var cumulativeLength: Float = 0
        for i in 0..<n {
            let pt = point(at: i)
            orderedPoints.append(pt)
            if i > 0 {
                cumulativeLength += simd_distance(orderedPoints[i - 1].position, pt.position)
            }
            arcLengths.append(cumulativeLength)
        }
        let invTotalLength: Float = cumulativeLength > 1e-6 ? (1.0 / cumulativeLength) : 0.0

        // 2. Compute unit segment tangents for miter calculation.
        segDirs.removeAll(keepingCapacity: true)
        for i in 0..<(n - 1) {
            let d = orderedPoints[i + 1].position - orderedPoints[i].position
            let len = simd_length(d)
            if len > 1e-6 {
                segDirs.append(d / len)
            } else {
                segDirs.append(segDirs.last ?? SIMD3<Float>(1, 0, 0))
            }
        }

        // Smoothed vertex tangents for fallback / endpoint direction.
        for i in 0..<n {
            let t: SIMD3<Float>
            if i == 0 {
                t = segDirs[0]
            } else if i == n - 1 {
                t = segDirs[n - 2]
            } else {
                let sum = segDirs[i - 1] + segDirs[i]
                let len = simd_length(sum)
                t = len > 1e-5 ? (sum / len) : segDirs[i]
            }
            tangents.append(t)
        }

        // Helper: stable billboard side vector perpendicular to segment direction and view ray.
        func billboardSide(dir: SIMD3<Float>, at pos: SIMD3<Float>) -> SIMD3<Float> {
            let toCam = cameraPosition - pos
            let camLen = simd_length(toCam)
            let viewDir = camLen > 1e-6 ? (toCam / camLen) : SIMD3<Float>(0, 0, 1)
            var side = simd_cross(viewDir, dir)
            var sideLen = simd_length(side)
            if sideLen < 1e-4 {
                // Parallel-view fallback: cross with fallbackUp, or orthogonal world axis if needed.
                var alt = config.fallbackUp
                if abs(simd_dot(alt, dir)) > 0.99 {
                    alt = abs(dir.x) < 0.9 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 0, 1)
                }
                side = simd_cross(alt, dir)
                sideLen = simd_length(side)
            }
            return sideLen > 1e-6 ? (side / sideLen) : SIMD3<Float>(1, 0, 0)
        }

        // 3. Emit 2 vertices per anchor point (left edge v=0, right edge v=1).
        mesh.vertices.reserveCapacity(n * 2)
        for i in 0..<n {
            let pt = orderedPoints[i]
            // u = 0 at tail (oldest), u = 1 at head (newest), monotonically increasing by arc length.
            let u: Float
            if invTotalLength > 0 {
                u = min(1, max(0, arcLengths[i] * invTotalLength))
            } else {
                u = Float(i) / Float(n - 1)
            }

            // Monotonic width taper and alpha fade from head (u=1) to tail (u=0).
            let widthCurve = pow(u, config.widthTaperExponent)
            let widthMultiplier = config.tailWidthRatio + (1.0 - config.tailWidthRatio) * widthCurve
            let halfWidth = 0.5 * config.baseWidth * widthMultiplier * pt.widthScale
            let alpha = pow(u, config.alphaFadeExponent)

            // Compute miter offset vector at interior corners and clamp sharp spikes.
            let offsetDir: SIMD3<Float>
            var miterScale: Float = 1.0
            if i == 0 {
                offsetDir = billboardSide(dir: segDirs[0], at: pt.position)
            } else if i == n - 1 {
                offsetDir = billboardSide(dir: segDirs[n - 2], at: pt.position)
            } else {
                let s0 = billboardSide(dir: segDirs[i - 1], at: pt.position)
                var s1 = billboardSide(dir: segDirs[i], at: pt.position)
                // Keep side orientation consistent if camera flip inverted one side.
                if simd_dot(s0, s1) < -0.999 {
                    s1 = -s1
                }
                let bisector = s0 + s1
                let bLen = simd_length(bisector)
                if bLen > 1e-4 {
                    let miter = bisector / bLen
                    let denom = max(abs(simd_dot(miter, s1)), 1e-3)
                    let rawScale = 1.0 / denom
                    offsetDir = miter
                    miterScale = config.clampMiter ? min(rawScale, config.maxMiterLimit) : rawScale
                } else {
                    // Exact 180-deg foldback: fall back to smoothed tangent side vector.
                    offsetDir = billboardSide(dir: tangents[i], at: pt.position)
                    miterScale = config.clampMiter ? config.maxMiterLimit : 10.0
                }
            }

            let offset = offsetDir * (halfWidth * miterScale)
            let leftPos = pt.position - offset
            let rightPos = pt.position + offset

            mesh.vertices.append(RibbonVertex(position: leftPos, uv: SIMD2<Float>(u, 0), alpha: alpha))
            mesh.vertices.append(RibbonVertex(position: rightPos, uv: SIMD2<Float>(u, 1), alpha: alpha))
        }

        // 4. Emit consistent counter-clockwise (camera-facing) indexed triangles.
        let quadCount = n - 1
        mesh.indices.reserveCapacity(quadCount * 6)
        for i in 0..<quadCount {
            let bl = UInt32(i * 2)
            let br = UInt32(i * 2 + 1)
            let tl = UInt32((i + 1) * 2)
            let tr = UInt32((i + 1) * 2 + 1)

            // Triangle 1: (bl, tl, br), Triangle 2: (br, tl, tr)
            // With side = cross(viewDir, dir), (tl - bl) = +dir and (br - bl) = +2*side,
            // so cross(dir, side) aligns with +viewDir (CCW camera-facing).
            mesh.indices.append(bl)
            mesh.indices.append(tl)
            mesh.indices.append(br)

            mesh.indices.append(br)
            mesh.indices.append(tl)
            mesh.indices.append(tr)
        }
    }

    public func buildMesh(cameraPosition: SIMD3<Float>) -> RibbonMesh {
        var mesh = RibbonMesh()
        buildMesh(cameraPosition: cameraPosition, into: &mesh)
        return mesh
    }
}
