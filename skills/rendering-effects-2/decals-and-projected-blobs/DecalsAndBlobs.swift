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

/// Oriented Bounding Box (OBB) decal projector in world space.
/// Projects along `-up` so surfaces with normal aligned to `+up` receive full opacity.
public struct DecalBox {
    public var center: SIMD3<Float>
    public var right: SIMD3<Float>
    public var up: SIMD3<Float>
    public var forward: SIMD3<Float>
    public var size: SIMD3<Float>       // full box extents (width, height, depth)
    public var cosFullAngle: Float      // dot(surfN, projN) >= cosFullAngle -> alpha = 1
    public var cosMaxAngle: Float       // dot(surfN, projN) <= cosMaxAngle  -> alpha = 0
    public var depthEdgeFade: Float     // fraction of box Y-half-extent to fade near top/bottom

    public init(
        center: SIMD3<Float>,
        right: SIMD3<Float> = SIMD3<Float>(1, 0, 0),
        up: SIMD3<Float> = SIMD3<Float>(0, 1, 0),
        forward: SIMD3<Float> = SIMD3<Float>(0, 0, 1),
        size: SIMD3<Float> = SIMD3<Float>(2.0, 1.0, 2.0),
        fullAngleDegrees: Float = 30.0,
        maxAngleDegrees: Float = 70.0,
        depthEdgeFade: Float = 0.0
    ) {
        self.center = center
        let u = simd_normalize(up)
        let r = simd_normalize(right - u * simd_dot(right, u))
        let f = simd_normalize(simd_cross(r, u))
        // Preserve requested forward handedness if opposite
        self.right = r
        self.up = u
        self.forward = simd_dot(f, forward) >= 0.0 ? f : -f
        self.size = SIMD3<Float>(max(1e-4, size.x), max(1e-4, size.y), max(1e-4, size.z))
        let fullRad = max(0.0, min(89.0, fullAngleDegrees)) * Float.pi / 180.0
        let maxRad = max(fullAngleDegrees + 0.5, min(90.0, maxAngleDegrees)) * Float.pi / 180.0
        self.cosFullAngle = cos(fullRad)
        self.cosMaxAngle = cos(maxRad)
        self.depthEdgeFade = max(0.0, min(0.49, depthEdgeFade))
    }

    /// Convenience factory for a floor projector rotated by `yawRadians` around world +Y.
    public static func floorProjector(
        center: SIMD3<Float>,
        yawRadians: Float,
        size: SIMD3<Float> = SIMD3<Float>(2.0, 1.0, 2.0),
        fullAngleDegrees: Float = 30.0,
        maxAngleDegrees: Float = 70.0,
        depthEdgeFade: Float = 0.0
    ) -> DecalBox {
        let c = cos(yawRadians)
        let s = sin(yawRadians)
        let r = SIMD3<Float>(c, 0, -s)
        let u = SIMD3<Float>(0, 1, 0)
        let f = SIMD3<Float>(s, 0, c)
        return DecalBox(
            center: center,
            right: r,
            up: u,
            forward: f,
            size: size,
            fullAngleDegrees: fullAngleDegrees,
            maxAngleDegrees: maxAngleDegrees,
            depthEdgeFade: depthEdgeFade
        )
    }
}

public struct DecalSample {
    public let inside: Bool
    public let localPos: SIMD3<Float>
    public let uv: SIMD2<Float>
    public let angleAlpha: Float
    public let depthAlpha: Float
    public let alpha: Float
}

/// Transforms a world-space point into decal local space [-0.5, 0.5]^3, rejects points outside
/// the OBB, computes projected UV (local.x + 0.5, local.z + 0.5), and applies normal-angle fade.
public func evaluateDecal(
    worldPos: SIMD3<Float>,
    surfaceNormal: SIMD3<Float>,
    decal: DecalBox,
    enableAngleFade: Bool = true
) -> DecalSample {
    let delta = worldPos - decal.center
    let lx = simd_dot(delta, decal.right) / decal.size.x
    let ly = simd_dot(delta, decal.up) / decal.size.y
    let lz = simd_dot(delta, decal.forward) / decal.size.z
    let local = SIMD3<Float>(lx, ly, lz)

    if abs(lx) > 0.5 || abs(ly) > 0.5 || abs(lz) > 0.5 {
        return DecalSample(inside: false, localPos: local, uv: .zero, angleAlpha: 0.0, depthAlpha: 0.0, alpha: 0.0)
    }

    let uv = SIMD2<Float>(lx + 0.5, lz + 0.5)
    let surfN = simd_normalize(surfaceNormal)
    let alignment = simd_dot(surfN, decal.up)

    let angleAlpha: Float
    if enableAngleFade {
        angleAlpha = smoothstep(decal.cosMaxAngle, decal.cosFullAngle, alignment)
    } else {
        angleAlpha = 1.0
    }

    let depthAlpha: Float
    if decal.depthEdgeFade > 1e-5 {
        depthAlpha = 1.0 - smoothstep(0.5 - decal.depthEdgeFade, 0.5, abs(ly))
    } else {
        depthAlpha = 1.0
    }

    return DecalSample(
        inside: true,
        localPos: local,
        uv: uv,
        angleAlpha: angleAlpha,
        depthAlpha: depthAlpha,
        alpha: angleAlpha * depthAlpha
    )
}

public struct BlobShadowConfig {
    public var baseRadius: Float
    public var radiusSpreadPerMeter: Float
    public var baseOpacity: Float
    public var maxShadowHeight: Float
    public var gaussianSharpness: Float
    public var baseDepthBias: Float
    public var distanceBiasScale: Float

    public init(
        baseRadius: Float = 0.48,
        radiusSpreadPerMeter: Float = 0.28,
        baseOpacity: Float = 0.72,
        maxShadowHeight: Float = 2.5,
        gaussianSharpness: Float = 3.2,
        baseDepthBias: Float = 0.004,
        distanceBiasScale: Float = 0.0005
    ) {
        self.baseRadius = max(0.05, baseRadius)
        self.radiusSpreadPerMeter = max(0.0, radiusSpreadPerMeter)
        self.baseOpacity = max(0.0, min(1.0, baseOpacity))
        self.maxShadowHeight = max(0.1, maxShadowHeight)
        self.gaussianSharpness = max(0.5, gaussianSharpness)
        self.baseDepthBias = max(0.0, baseDepthBias)
        self.distanceBiasScale = max(0.0, distanceBiasScale)
    }
}

public struct BlobShadowSample {
    public let opacity: Float
    public let radius: Float
    public let heightFactor: Float
}

/// Evaluates an analytic grounded blob shadow on a floor at `groundY` from a character/object
/// whose bottom rests at `casterHeightAboveGround`. Softens and fades monotonically as height grows.
public func evaluateBlobShadow(
    groundXZ: SIMD2<Float>,
    casterXZ: SIMD2<Float>,
    casterHeightAboveGround: Float,
    config: BlobShadowConfig
) -> BlobShadowSample {
    let h = casterHeightAboveGround
    if h < -0.05 || h >= config.maxShadowHeight {
        return BlobShadowSample(opacity: 0.0, radius: config.baseRadius, heightFactor: 0.0)
    }

    let hClamped = max(0.0, h)
    let heightT = hClamped / config.maxShadowHeight
    let radius = config.baseRadius + config.radiusSpreadPerMeter * hClamped
    let heightFactor = pow(max(0.0, 1.0 - heightT), 1.35)

    let dist = simd_length(groundXZ - casterXZ)
    let u = dist / radius
    if u >= 1.0 {
        return BlobShadowSample(opacity: 0.0, radius: radius, heightFactor: heightFactor)
    }

    // Smooth Gaussian core windowed cleanly to exact 0 at u = 1 so the quad boundary never shows.
    let gauss = exp(-config.gaussianSharpness * u * u)
    let window = 1.0 - smoothstep(0.68, 1.0, u)
    let opacity = config.baseOpacity * heightFactor * gauss * window

    return BlobShadowSample(opacity: opacity, radius: radius, heightFactor: heightFactor)
}

/// Offsets a decal or blob-shadow quad slightly along the surface normal to prevent z-fighting,
/// scaling modestly with camera distance to match perspective depth-buffer precision loss.
public func depthBiasedSurfacePosition(
    surfacePos: SIMD3<Float>,
    surfaceNormal: SIMD3<Float>,
    cameraPos: SIMD3<Float>,
    baseBias: Float = 0.004,
    distanceScale: Float = 0.0005
) -> SIMD3<Float> {
    let dist = simd_length(surfacePos - cameraPos)
    let offset = baseBias + dist * distanceScale
    return surfacePos + simd_normalize(surfaceNormal) * offset
}
