import Foundation
import simd

/// Deterministic SplitMix64 pseudo-random number generator (no global state).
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

    /// Returns a deterministic Float in [0, 1).
    public mutating func nextFloat01() -> Float {
        let bits = nextUInt64() >> 40
        return Float(bits) / Float(1 << 24)
    }

    /// Returns a deterministic Float in [minVal, maxVal].
    public mutating func range(_ minVal: Float, _ maxVal: Float) -> Float {
        minVal + (maxVal - minVal) * nextFloat01()
    }
}

/// Linear keyframe for scalar curves (such as size over normalized lifetime).
public struct FloatKeyframe {
    public var time: Float
    public var value: Float

    public init(time: Float, value: Float) {
        self.time = time
        self.value = value
    }
}

/// Linear keyframe for RGBA color/alpha curves over normalized lifetime.
public struct ColorKeyframe {
    public var time: Float
    public var color: SIMD4<Float>

    public init(time: Float, color: SIMD4<Float>) {
        self.time = time
        self.color = color
    }
}

/// Piecewise-linear scalar curve over normalized time [0, 1].
public struct FloatCurve {
    public var keys: [FloatKeyframe]

    public init(_ keys: [FloatKeyframe]) {
        self.keys = keys.sorted { $0.time < $1.time }
    }

    public func evaluate(_ t: Float) -> Float {
        guard let first = keys.first else { return 1.0 }
        if keys.count == 1 || t <= first.time { return first.value }
        guard let last = keys.last, t < last.time else { return keys.last?.value ?? 1.0 }
        for i in 0..<(keys.count - 1) {
            let a = keys[i]
            let b = keys[i + 1]
            if t >= a.time && t <= b.time {
                let span = max(b.time - a.time, 1e-6)
                let frac = (t - a.time) / span
                return a.value + (b.value - a.value) * frac
            }
        }
        return last.value
    }
}

/// Piecewise-linear RGBA curve over normalized time [0, 1].
public struct ColorCurve {
    public var keys: [ColorKeyframe]

    public init(_ keys: [ColorKeyframe]) {
        self.keys = keys.sorted { $0.time < $1.time }
    }

    public func evaluate(_ t: Float) -> SIMD4<Float> {
        guard let first = keys.first else { return SIMD4<Float>(1, 1, 1, 1) }
        if keys.count == 1 || t <= first.time { return first.color }
        guard let last = keys.last, t < last.time else { return keys.last?.color ?? SIMD4<Float>(1, 1, 1, 1) }
        for i in 0..<(keys.count - 1) {
            let a = keys[i]
            let b = keys[i + 1]
            if t >= a.time && t <= b.time {
                let span = max(b.time - a.time, 1e-6)
                let frac = (t - a.time) / span
                return a.color + (b.color - a.color) * frac
            }
        }
        return last.color
    }
}

/// Supported emitter launch geometries.
public enum EmitterShape {
    /// Isotropic 3D (or 2D planar when planarXY=true) point burst.
    case pointBurst(origin: SIMD3<Float>, planarXY: Bool = false)
    /// Directional cone emitting within `halfAngleRadians` of `direction`.
    case cone(origin: SIMD3<Float>, direction: SIMD3<Float>, halfAngleRadians: Float, planarXY: Bool = false)
    /// Circular ring of radius `radius` perpendicular to `normal`, launching radially outward.
    case ring(origin: SIMD3<Float>, normal: SIMD3<Float>, radius: Float)
}

/// Optional child burst spawned when a primary particle expires.
public struct DeathSubEmitter {
    public var count: Int
    public var speedRange: ClosedRange<Float>
    public var lifetimeRange: ClosedRange<Float>
    public var sizeScale: Float
    public var planarXY: Bool

    public init(
        count: Int = 4,
        speedRange: ClosedRange<Float> = 1.5...3.5,
        lifetimeRange: ClosedRange<Float> = 0.25...0.45,
        sizeScale: Float = 0.55,
        planarXY: Bool = false
    ) {
        self.count = max(0, count)
        self.speedRange = speedRange
        self.lifetimeRange = lifetimeRange
        self.sizeScale = max(0.05, sizeScale)
        self.planarXY = planarXY
    }
}

/// Full emitter & simulation configuration.
public struct ParticleEmitterConfig {
    public var shape: EmitterShape
    public var speedRange: ClosedRange<Float>
    public var lifetimeRange: ClosedRange<Float>
    public var baseSizeRange: ClosedRange<Float>
    public var gravity: SIMD3<Float>
    /// Quadratic aerodynamic drag coefficient (a_drag = -drag * |v| * v).
    public var quadraticDrag: Float
    /// Amplitude of sinusoidal curl-like wind turbulence acceleration.
    public var turbulenceStrength: Float
    public var turbulenceFrequency: Float
    public var sizeOverLife: FloatCurve
    public var colorOverLife: ColorCurve
    public var deathSubEmitter: DeathSubEmitter?

    public init(
        shape: EmitterShape = .pointBurst(origin: .zero, planarXY: false),
        speedRange: ClosedRange<Float> = 2.0...5.0,
        lifetimeRange: ClosedRange<Float> = 0.6...1.2,
        baseSizeRange: ClosedRange<Float> = 0.8...1.2,
        gravity: SIMD3<Float> = SIMD3<Float>(0, -9.81, 0),
        quadraticDrag: Float = 0.25,
        turbulenceStrength: Float = 0.0,
        turbulenceFrequency: Float = 1.8,
        sizeOverLife: FloatCurve = FloatCurve([
            FloatKeyframe(time: 0.0, value: 0.5),
            FloatKeyframe(time: 0.3, value: 1.0),
            FloatKeyframe(time: 1.0, value: 0.0),
        ]),
        colorOverLife: ColorCurve = ColorCurve([
            ColorKeyframe(time: 0.0, color: SIMD4<Float>(1.0, 0.95, 0.6, 1.0)),
            ColorKeyframe(time: 0.5, color: SIMD4<Float>(1.0, 0.45, 0.1, 0.8)),
            ColorKeyframe(time: 1.0, color: SIMD4<Float>(0.3, 0.1, 0.05, 0.0)),
        ]),
        deathSubEmitter: DeathSubEmitter? = nil
    ) {
        self.shape = shape
        self.speedRange = speedRange
        self.lifetimeRange = lifetimeRange
        self.baseSizeRange = baseSizeRange
        self.gravity = gravity
        self.quadraticDrag = max(0, quadraticDrag)
        self.turbulenceStrength = max(0, turbulenceStrength)
        self.turbulenceFrequency = max(0.01, turbulenceFrequency)
        self.sizeOverLife = sizeOverLife
        self.colorOverLife = colorOverLife
        self.deathSubEmitter = deathSubEmitter
    }
}

/// Compact, contiguous particle record stored inside the fixed-capacity pool.
public struct Particle {
    public var position: SIMD3<Float> = .zero
    public var velocity: SIMD3<Float> = .zero
    public var color: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1)
    public var age: Float = 0
    public var lifetime: Float = 1
    public var baseSize: Float = 1
    public var size: Float = 1
    public var isChild: Bool = false

    public var normalizedAge: Float {
        min(1.0, max(0.0, age / max(lifetime, 1e-6)))
    }
}

/// Zero-allocation fixed-capacity CPU particle system with O(1) swap-remove compaction.
public final class CPUParticleSystem {
    public let capacity: Int
    public var config: ParticleEmitterConfig

    /// Contiguous preallocated particle pool; live particles always occupy `0..<activeCount`.
    public private(set) var particles: [Particle]
    public private(set) var activeCount: Int = 0
    public private(set) var totalSpawned: Int = 0
    public private(set) var totalExpired: Int = 0
    public private(set) var totalSubSpawned: Int = 0

    private var rng: SplitMix64
    private var simTime: Float = 0

    public init(capacity: Int, seed: UInt64 = 0xC0FFEE_1234, config: ParticleEmitterConfig = ParticleEmitterConfig()) {
        self.capacity = max(1, capacity)
        self.config = config
        self.particles = Array(repeating: Particle(), count: self.capacity)
        self.rng = SplitMix64(seed: seed)
    }

    public func clear() {
        activeCount = 0
        simTime = 0
    }

    /// Emits up to `count` particles without ever exceeding `capacity`.
    /// Returns the number of particles actually spawned.
    @discardableResult
    public func emit(count: Int) -> Int {
        guard count > 0 else { return 0 }
        let room = capacity - activeCount
        let toSpawn = min(count, room)
        guard toSpawn > 0 else { return 0 }

        for _ in 0..<toSpawn {
            let (pos, dir) = sampleShape(config.shape)
            let speed = rng.range(config.speedRange.lowerBound, config.speedRange.upperBound)
            let life = max(0.001, rng.range(config.lifetimeRange.lowerBound, config.lifetimeRange.upperBound))
            let baseSize = max(0.001, rng.range(config.baseSizeRange.lowerBound, config.baseSizeRange.upperBound))

            var p = Particle()
            p.position = pos
            p.velocity = dir * speed
            p.age = 0
            p.lifetime = life
            p.baseSize = baseSize
            p.size = baseSize * config.sizeOverLife.evaluate(0)
            p.color = config.colorOverLife.evaluate(0)
            p.isChild = false

            particles[activeCount] = p
            activeCount += 1
            totalSpawned += 1
        }
        return toSpawn
    }

    /// Steps all active particles forward by `dt` seconds with zero heap allocations.
    public func step(dt: Float) {
        guard dt > 0, activeCount > 0 else { return }
        simTime += dt

        let gravity = config.gravity
        let drag = config.quadraticDrag
        let turbAmp = config.turbulenceStrength
        let turbFreq = config.turbulenceFrequency
        let subCfg = config.deathSubEmitter

        // Iterate only over currently active particles (new sub-emitter spawns appended at the tail
        // start at age 0 and are integrated on the next step).
        var i = 0
        var end = activeCount
        while i < end {
            var p = particles[i]
            p.age += dt

            if p.age >= p.lifetime {
                let deathPos = p.position
                let wasChild = p.isChild
                let parentBaseSize = p.baseSize

                // O(1) swap-remove: pull last active slot into hole `i`.
                let lastIdx = activeCount - 1
                if i < lastIdx {
                    particles[i] = particles[lastIdx]
                }
                activeCount -= 1
                totalExpired += 1

                // If we swapped from before `end`, keep `i` unchanged and shrink `end` by 1.
                // If `activeCount` had already grown past `end` (from child spawns), move
                // the element at `end - 1` into `i` only via keeping `end = min(end, activeCount)`.
                if lastIdx < end {
                    end -= 1
                } else {
                    // Swapped a freshly spawned child into `i`: move it past `end` isn't needed,
                    // just advance `i` after checking so we don't double-step it this frame.
                    // Better: keep strict partitioning by swapping with `end - 1` then `lastIdx`.
                    // Undo simple swap: place `particles[end - 1]` at `i`, and `particles[lastIdx]` at `end - 1`.
                    if i < end - 1 {
                        let newlyMovedChild = particles[i]
                        particles[i] = particles[end - 1]
                        particles[end - 1] = newlyMovedChild
                    }
                    end -= 1
                }

                // Trigger optional death sub-emitter for primary particles only.
                if !wasChild, let sub = subCfg, sub.count > 0 {
                    spawnSubBurst(at: deathPos, parentBaseSize: parentBaseSize, sub: sub)
                }
                continue
            }

            // 1. Gravity + optional sinusoidal curl-like wind turbulence.
            var vel = p.velocity + gravity * dt
            if turbAmp > 0 {
                let px = p.position.x * turbFreq
                let py = p.position.y * turbFreq
                let pz = p.position.z * turbFreq
                let phase = simTime * 2.1
                let curl = SIMD3<Float>(
                    sin(py + phase) - cos(pz * 0.7 - phase * 0.6),
                    cos(px - phase * 0.8) - sin(pz + phase * 0.5),
                    sin(px * 0.6 + py * 0.8 + phase)
                )
                vel += curl * (turbAmp * dt)
            }

            // 2. Unconditionally stable quadratic drag: dv/dt = -k * |v| * v.
            // Closed-form speed update: v_new = v / (1 + k * |v| * dt), never reverses sign.
            if drag > 0 {
                let speed = simd_length(vel)
                if speed > 1e-6 {
                    let scale = 1.0 / (1.0 + drag * speed * dt)
                    vel *= scale
                }
            }

            p.velocity = vel
            p.position += vel * dt

            let t = p.normalizedAge
            p.size = p.baseSize * config.sizeOverLife.evaluate(t)
            p.color = config.colorOverLife.evaluate(t)

            particles[i] = p
            i += 1
        }
    }

    private func spawnSubBurst(at origin: SIMD3<Float>, parentBaseSize: Float, sub: DeathSubEmitter) {
        let room = capacity - activeCount
        let toSpawn = min(sub.count, room)
        guard toSpawn > 0 else { return }

        for _ in 0..<toSpawn {
            let dir = randomUnitDirection(planarXY: sub.planarXY)
            let speed = rng.range(sub.speedRange.lowerBound, sub.speedRange.upperBound)
            let life = max(0.001, rng.range(sub.lifetimeRange.lowerBound, sub.lifetimeRange.upperBound))
            let bSize = max(0.001, parentBaseSize * sub.sizeScale)

            var child = Particle()
            child.position = origin
            child.velocity = dir * speed
            child.age = 0
            child.lifetime = life
            child.baseSize = bSize
            child.size = bSize * config.sizeOverLife.evaluate(0)
            child.color = config.colorOverLife.evaluate(0)
            child.isChild = true

            particles[activeCount] = child
            activeCount += 1
            totalSpawned += 1
            totalSubSpawned += 1
        }
    }

    private func randomUnitDirection(planarXY: Bool) -> SIMD3<Float> {
        if planarXY {
            let theta = rng.range(0, 2.0 * Float.pi)
            return SIMD3<Float>(cos(theta), sin(theta), 0)
        }
        let z = rng.range(-1.0, 1.0)
        let theta = rng.range(0, 2.0 * Float.pi)
        let r = sqrt(max(0, 1.0 - z * z))
        return SIMD3<Float>(r * cos(theta), r * sin(theta), z)
    }

    private func orthonormalBasis(around axis: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        let w = simd_length_squared(axis) > 1e-6 ? simd_normalize(axis) : SIMD3<Float>(0, 1, 0)
        let ref = abs(w.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let u = simd_normalize(simd_cross(ref, w))
        let v = simd_cross(w, u)
        return (u, v, w)
    }

    private func sampleShape(_ shape: EmitterShape) -> (SIMD3<Float>, SIMD3<Float>) {
        switch shape {
        case .pointBurst(let origin, let planarXY):
            return (origin, randomUnitDirection(planarXY: planarXY))

        case .cone(let origin, let direction, let halfAngle, let planarXY):
            let clampedHalf = max(0, min(Float.pi, halfAngle))
            let axis = simd_length_squared(direction) > 1e-6 ? simd_normalize(direction) : SIMD3<Float>(0, 1, 0)
            if planarXY {
                let baseAngle = atan2(axis.y, axis.x)
                let offset = rng.range(-clampedHalf, clampedHalf)
                let a = baseAngle + offset
                return (origin, SIMD3<Float>(cos(a), sin(a), 0))
            }
            let (u, v, w) = orthonormalBasis(around: axis)
            // Uniform solid-angle sampling inside the spherical cap.
            let cosMin = cos(clampedHalf)
            let cosTheta = rng.range(cosMin, 1.0)
            let sinTheta = sqrt(max(0, 1.0 - cosTheta * cosTheta))
            let phi = rng.range(0, 2.0 * Float.pi)
            let dir = u * (sinTheta * cos(phi)) + v * (sinTheta * sin(phi)) + w * cosTheta
            return (origin, simd_normalize(dir))

        case .ring(let origin, let normal, let radius):
            let (u, v, _) = orthonormalBasis(around: normal)
            let phi = rng.range(0, 2.0 * Float.pi)
            let radial = simd_normalize(u * cos(phi) + v * sin(phi))
            let pos = origin + radial * max(0, radius)
            return (pos, radial)
        }
    }
}
