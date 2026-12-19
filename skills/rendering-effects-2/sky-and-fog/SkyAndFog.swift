import Foundation
import simd

/// Analytic procedural sky parameters supporting smooth noon, sunset, and night transitions.
public struct SkyConfig {
    /// Unit direction pointing toward the sun (y = sin(elevation)).
    public var sunDirection: SIMD3<Float>
    /// Angular radius of the visible sun disc in radians (~0.0093 rad = 0.53 deg real sun; stylized 0.028 rad).
    public var sunAngularRadius: Float
    /// Henyey-Greenstein forward-scattering anisotropy g in (0, 0.99).
    public var mieAnisotropy: Float
    /// Strength of the Mie forward-scattering halo around the sun.
    public var mieStrength: Float
    /// Intensity multiplier for the crisp sun disc.
    public var sunDiscIntensity: Float
    /// Horizon-to-zenith curve exponent (higher = tighter horizon band).
    public var horizonExponent: Float

    public init(
        sunDirection: SIMD3<Float> = simd_normalize(SIMD3<Float>(0.25, 0.85, -0.45)),
        sunAngularRadius: Float = 0.030,
        mieAnisotropy: Float = 0.78,
        mieStrength: Float = 0.42,
        sunDiscIntensity: Float = 4.5,
        horizonExponent: Float = 3.0
    ) {
        self.sunDirection = simd_length_squared(sunDirection) > 1e-6
            ? simd_normalize(sunDirection)
            : SIMD3<Float>(0, 1, 0)
        self.sunAngularRadius = max(0.002, sunAngularRadius)
        self.mieAnisotropy = max(0.0, min(0.98, mieAnisotropy))
        self.mieStrength = max(0.0, mieStrength)
        self.sunDiscIntensity = max(0.0, sunDiscIntensity)
        self.horizonExponent = max(0.5, horizonExponent)
    }

    /// Convenience factory from elevation and azimuth angles in degrees.
    public static func fromSunAngles(
        elevationDegrees: Float,
        azimuthDegrees: Float = 0.0,
        sunAngularRadius: Float = 0.030,
        mieAnisotropy: Float = 0.78,
        mieStrength: Float = 0.42
    ) -> SkyConfig {
        let el = elevationDegrees * Float.pi / 180.0
        let az = azimuthDegrees * Float.pi / 180.0
        let dir = SIMD3<Float>(cos(el) * sin(az), sin(el), -cos(el) * cos(az))
        return SkyConfig(
            sunDirection: dir,
            sunAngularRadius: sunAngularRadius,
            mieAnisotropy: mieAnisotropy,
            mieStrength: mieStrength
        )
    }
}

/// Supported atmospheric fog attenuation models.
public enum FogMode {
    case linear(start: Float, end: Float)
    case exponential(density: Float)
    case exponentialSquared(density: Float)
    /// Analytical ray integral through an exponentially decaying height atmosphere.
    /// Pools dense mist in low valleys (`y <= baseHeight`) while leaving peaks clear.
    case exponentialHeight(baseDensity: Float, heightFalloff: Float, baseHeight: Float)
}

public struct SkyAndFog {
    public var sky: SkyConfig

    public init(sky: SkyConfig = SkyConfig()) {
        self.sky = sky
    }

    @inline(__always)
    public static func clamp01(_ x: Float) -> Float {
        min(1.0, max(0.0, x))
    }

    @inline(__always)
    public static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = clamp01((x - edge0) / max(edge1 - edge0, 1e-6))
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    public static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        a + (b - a) * clamp01(t)
    }

    /// Henyey-Greenstein phase function for Mie forward scattering.
    public static func henyeyGreenstein(cosTheta: Float, g: Float) -> Float {
        let g2 = g * g
        let denom = max(1.0 + g2 - 2.0 * g * cosTheta, 1e-4)
        return (1.0 - g2) / (4.0 * Float.pi * pow(denom, 1.5))
    }

    /// Returns blended zenith, horizon, and sun tint colors for the current sun elevation.
    public func atmosphericPalette() -> (zenith: SIMD3<Float>, horizon: SIMD3<Float>, sunTint: SIMD3<Float>, sunsetWeight: Float) {
        let sunAlt = sky.sunDirection.y

        // Smooth regime weights across sun elevation.
        let dayWeight = Self.smoothstep(-0.08, 0.35, sunAlt)
        let sunsetPeak = exp(-pow((sunAlt - 0.03) / 0.15, 2.0))
        let sunsetWeight = sunsetPeak * Self.smoothstep(-0.22, -0.02, sunAlt)

        // Base linear-RGB anchors for night, golden sunset, and noon.
        let nightZenith = SIMD3<Float>(0.012, 0.018, 0.068)
        let nightHorizon = SIMD3<Float>(0.042, 0.062, 0.145)

        let dayZenith = SIMD3<Float>(0.065, 0.245, 0.720)
        let dayHorizon = SIMD3<Float>(0.540, 0.750, 0.945)

        let sunsetZenith = SIMD3<Float>(0.110, 0.140, 0.360)
        let sunsetHorizon = SIMD3<Float>(0.980, 0.420, 0.130)

        let baseZenith = Self.mix(nightZenith, dayZenith, dayWeight)
        let baseHorizon = Self.mix(nightHorizon, dayHorizon, dayWeight)

        let zenith = Self.mix(baseZenith, sunsetZenith, sunsetWeight * 0.85)
        let horizon = Self.mix(baseHorizon, sunsetHorizon, sunsetWeight * 0.92)

        let noonSun = SIMD3<Float>(1.00, 0.96, 0.88)
        let lowSun = SIMD3<Float>(1.00, 0.46, 0.16)
        let sunTint = Self.mix(lowSun, noonSun, Self.smoothstep(0.02, 0.38, sunAlt))

        return (zenith, horizon, sunTint, sunsetWeight)
    }

    /// Evaluates linear-RGB sky dome radiance for a unit view ray direction.
    public func evaluateSky(viewDirection rawDir: SIMD3<Float>, includeSunDisc: Bool = true) -> SIMD3<Float> {
        let viewDir = simd_length_squared(rawDir) > 1e-6 ? simd_normalize(rawDir) : SIMD3<Float>(0, 1, 0)
        let sunDir = sky.sunDirection
        let sunAlt = sunDir.y
        let (zenith, horizon, sunTint, sunsetWeight) = atmosphericPalette()

        let up = max(0.0, viewDir.y)
        let horizonBand = pow(1.0 - up, sky.horizonExponent)
        var color = Self.mix(zenith, horizon, horizonBand)

        // Directional sunset horizon glow concentrated toward the sun azimuth.
        let cosTheta = max(-1.0, min(1.0, simd_dot(viewDir, sunDir)))
        let forward = max(0.0, cosTheta)
        let sunAbove = Self.smoothstep(-0.08, 0.05, sunAlt)

        if sunsetWeight > 1e-4 {
            let glow = pow(forward, 3.0) * pow(1.0 - up, 2.2) * sunsetWeight
            color += SIMD3<Float>(0.75, 0.28, 0.06) * glow
        }

        // Mie forward-scattering halo (Henyey-Greenstein + subtle wide glow).
        if sunAbove > 1e-4 {
            let hg = Self.henyeyGreenstein(cosTheta: cosTheta, g: sky.mieAnisotropy)
            let mieHalo = min(hg, 8.0) * sky.mieStrength * sunAbove
            color += sunTint * mieHalo
        }

        // Crisp angular sun disc.
        if includeSunDisc && sunAbove > 1e-4 {
            let outerCos = cos(sky.sunAngularRadius * 1.35)
            let innerCos = cos(sky.sunAngularRadius * 0.82)
            let disc = Self.smoothstep(outerCos, innerCos, cosTheta) * sunAbove
            color += sunTint * (disc * sky.sunDiscIntensity)
        }

        return simd_max(color, SIMD3<Float>(repeating: 0))
    }

    /// Computes fog blend factor in [0, 1] for any of the four supported fog modes.
    public func fogFactor(cameraPos: SIMD3<Float>, targetPos: SIMD3<Float>, mode: FogMode) -> Float {
        let delta = targetPos - cameraPos
        let distance = simd_length(delta)
        guard distance > 1e-6 else { return 0.0 }

        switch mode {
        case .linear(let start, let end):
            let span = max(end - start, 1e-5)
            return Self.clamp01((distance - start) / span)

        case .exponential(let density):
            let d = max(0.0, density) * distance
            return Self.clamp01(1.0 - exp(-d))

        case .exponentialSquared(let density):
            let d = max(0.0, density) * distance
            return Self.clamp01(1.0 - exp(-(d * d)))

        case .exponentialHeight(let baseDensity, let heightFalloff, let baseHeight):
            let d0 = max(0.0, baseDensity)
            let b = max(0.0, heightFalloff)
            if d0 <= 0 { return 0.0 }
            if b <= 1e-6 {
                return Self.clamp01(1.0 - exp(-d0 * distance))
            }

            let y0 = cameraPos.y - baseHeight
            let dy = delta.y
            let bdy = b * dy

            // Analytical line integral of d0 * exp(-b * (y(t) - baseHeight)) along t in [0, distance].
            // Clamp exponents to prevent overflow when deeply below baseHeight.
            let expArg0 = max(-40.0, min(40.0, -b * y0))
            let opticalDepth: Float
            if abs(bdy) < 1e-4 {
                // Smooth midpoint Taylor limit as dy -> 0 (zero divide-by-zero risk).
                let midArg = max(-40.0, min(40.0, -b * (y0 + 0.5 * dy)))
                opticalDepth = d0 * distance * exp(midArg)
            } else {
                let factor = (1.0 - exp(max(-40.0, min(40.0, -bdy)))) / bdy
                opticalDepth = d0 * distance * exp(expArg0) * factor
            }
            return Self.clamp01(1.0 - exp(-max(0.0, opticalDepth)))
        }
    }

    /// Computes directional aerial-perspective fog color matching the horizon and sun in-scattering
    /// so distant mountain ridges melt seamlessly into the sky dome.
    public func fogColor(viewDirection rawDir: SIMD3<Float>) -> SIMD3<Float> {
        let viewDir = simd_length_squared(rawDir) > 1e-6 ? simd_normalize(rawDir) : SIMD3<Float>(0, 0, -1)
        // Sample the horizon-clamped sky direction without the hard sun disc.
        let horizonView = simd_normalize(SIMD3<Float>(viewDir.x, max(0.0, viewDir.y * 0.25), viewDir.z))
        let baseHorizonSky = evaluateSky(viewDirection: horizonView, includeSunDisc: false)

        let sunAbove = Self.smoothstep(-0.08, 0.05, sky.sunDirection.y)
        let cosTheta = max(0.0, simd_dot(viewDir, sky.sunDirection))
        let (_, _, sunTint, _) = atmosphericPalette()
        let inScatter = pow(cosTheta, 5.0) * 0.35 * sunAbove
        return baseHorizonSky + sunTint * inScatter
    }

    /// Composites a lit surface color with atmospheric fog for a given world ray.
    public func applyFog(
        surfaceColor: SIMD3<Float>,
        cameraPos: SIMD3<Float>,
        targetPos: SIMD3<Float>,
        mode: FogMode
    ) -> (color: SIMD3<Float>, fogFactor: Float) {
        let delta = targetPos - cameraPos
        let factor = fogFactor(cameraPos: cameraPos, targetPos: targetPos, mode: mode)
        let viewDir = simd_length_squared(delta) > 1e-6 ? simd_normalize(delta) : SIMD3<Float>(0, 0, -1)
        let fColor = fogColor(viewDirection: viewDir)
        let out = Self.mix(surfaceColor, fColor, factor)
        return (out, factor)
    }

    /// ACES-inspired filmic tonemap + sRGB gamma helper for display/debug output.
    public static func tonemapSRGB(_ linear: SIMD3<Float>) -> SIMD3<Float> {
        let x = simd_max(linear, SIMD3<Float>(repeating: 0))
        let num = x * (2.51 * x + 0.03)
        let den = x * (2.43 * x + 0.59) + 0.14
        let mapped = simd_clamp(num / den, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
        return SIMD3<Float>(
            pow(mapped.x, 1.0 / 2.2),
            pow(mapped.y, 1.0 / 2.2),
            pow(mapped.z, 1.0 / 2.2)
        )
    }
}
