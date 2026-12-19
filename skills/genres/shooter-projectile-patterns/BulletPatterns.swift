import Foundation
import simd

// MARK: - Deterministic RNG

public struct SplitMix64 {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    public mutating func nextFloat() -> Float {
        Float(nextUInt64() >> 40) / Float(1 << 24)
    }
}

// MARK: - Bullet & Motion Model

public enum BulletMotion: Int, Codable {
    case linear = 0
    case sineRibbon = 1
}

public struct Bullet: Equatable {
    public var origin: SIMD2<Float> = .zero
    public var position: SIMD2<Float> = .zero
    public var velocity: SIMD2<Float> = .zero
    public var forward: SIMD2<Float> = SIMD2<Float>(1, 0)
    public var speed: Float = 0
    public var radius: Float = 5.0
    public var age: Float = 0
    public var maxAge: Float = 10.0
    public var motion: BulletMotion = .linear
    public var lateralAmp: Float = 0
    public var lateralFreq: Float = 0
    public var lateralPhase: Float = 0
    public var tag: UInt8 = 0

    public init() {}
}

public struct ArenaBounds {
    public var minX: Float
    public var maxX: Float
    public var minY: Float
    public var maxY: Float

    public init(halfWidth: Float = 260, halfHeight: Float = 260) {
        self.minX = -halfWidth
        self.maxX = halfWidth
        self.minY = -halfHeight
        self.maxY = halfHeight
    }

    @inline(__always)
    public func contains(_ p: SIMD2<Float>, margin: Float = 0) -> Bool {
        p.x >= minX - margin && p.x <= maxX + margin && p.y >= minY - margin && p.y <= maxY + margin
    }
}

// MARK: - Fixed-Capacity Zero-Allocation Bullet Pool

/// Contiguous swap-remove pool. All active bullets occupy `storage[0..<activeCount]`.
/// Once initialized with `capacity`, spawning, stepping, and recycling perform zero heap allocations.
public struct BulletPool {
    public let capacity: Int
    public let bounds: ArenaBounds
    public private(set) var storage: [Bullet]
    public private(set) var activeCount: Int = 0
    public private(set) var peakActive: Int = 0
    public private(set) var totalSpawned: Int = 0
    public private(set) var droppedCount: Int = 0

    public init(capacity: Int, bounds: ArenaBounds = ArenaBounds()) {
        self.capacity = max(1, capacity)
        self.bounds = bounds
        self.storage = Array(repeating: Bullet(), count: self.capacity)
    }

    public mutating func reset() {
        activeCount = 0
        peakActive = 0
        totalSpawned = 0
        droppedCount = 0
    }

    @discardableResult
    @inline(__always)
    public mutating func spawnLinear(
        origin: SIMD2<Float>,
        angle: Float,
        speed: Float,
        radius: Float = 5.0,
        maxAge: Float = 10.0,
        tag: UInt8 = 0
    ) -> Bool {
        guard activeCount < capacity else {
            droppedCount += 1
            return false
        }
        let dir = SIMD2<Float>(cos(angle), sin(angle))
        var b = Bullet()
        b.origin = origin
        b.position = origin
        b.forward = dir
        b.speed = speed
        b.velocity = dir * speed
        b.radius = radius
        b.age = 0
        b.maxAge = maxAge
        b.motion = .linear
        b.tag = tag
        storage[activeCount] = b
        activeCount += 1
        totalSpawned += 1
        if activeCount > peakActive { peakActive = activeCount }
        return true
    }

    @discardableResult
    @inline(__always)
    public mutating func spawnSineRibbon(
        origin: SIMD2<Float>,
        angle: Float,
        speed: Float,
        lateralAmp: Float,
        lateralFreq: Float,
        lateralPhase: Float,
        radius: Float = 5.0,
        maxAge: Float = 10.0,
        tag: UInt8 = 0
    ) -> Bool {
        guard activeCount < capacity else {
            droppedCount += 1
            return false
        }
        let dir = SIMD2<Float>(cos(angle), sin(angle))
        let perp = SIMD2<Float>(-dir.y, dir.x)
        var b = Bullet()
        b.origin = origin
        b.forward = dir
        b.speed = speed
        b.radius = radius
        b.age = 0
        b.maxAge = maxAge
        b.motion = .sineRibbon
        b.lateralAmp = lateralAmp
        b.lateralFreq = lateralFreq
        b.lateralPhase = lateralPhase
        b.tag = tag
        b.position = origin + perp * (lateralAmp * sin(lateralPhase))
        b.velocity = dir * speed + perp * (lateralAmp * lateralFreq * cos(lateralPhase))
        storage[activeCount] = b
        activeCount += 1
        totalSpawned += 1
        if activeCount > peakActive { peakActive = activeCount }
        return true
    }

    /// Advances all active bullets by fixed timestep `dt` and recycles expired or out-of-bounds slots.
    public mutating func step(dt: Float) {
        var i = 0
        while i < activeCount {
            storage[i].age += dt
            let age = storage[i].age

            switch storage[i].motion {
            case .linear:
                storage[i].position += storage[i].velocity * dt
            case .sineRibbon:
                let dir = storage[i].forward
                let perp = SIMD2<Float>(-dir.y, dir.x)
                let phase = storage[i].lateralFreq * age + storage[i].lateralPhase
                let offset = storage[i].lateralAmp * sin(phase)
                let latVel = storage[i].lateralAmp * storage[i].lateralFreq * cos(phase)
                storage[i].position = storage[i].origin + dir * (storage[i].speed * age) + perp * offset
                storage[i].velocity = dir * storage[i].speed + perp * latVel
            }

            let outOfBounds = !bounds.contains(storage[i].position, margin: storage[i].radius)
            if outOfBounds || age >= storage[i].maxAge {
                activeCount -= 1
                if i < activeCount {
                    storage[i] = storage[activeCount]
                }
            } else {
                i += 1
            }
        }
    }

    public func activeBullets() -> ArraySlice<Bullet> {
        storage[0..<activeCount]
    }
}

// MARK: - 5 Classic Bullet-Hell Pattern Emitters

public struct PatternEmitter {
    public static let twoPi: Float = 2.0 * Float.pi

    /// 1. Radial Ring: N evenly spaced bullets around 360 degrees.
    @discardableResult
    public static func emitRadialRing(
        into pool: inout BulletPool,
        origin: SIMD2<Float>,
        count: Int,
        speed: Float,
        baseAngle: Float = 0,
        radius: Float = 5.0,
        tag: UInt8 = 1
    ) -> Int {
        guard count > 0 else { return 0 }
        let step = twoPi / Float(count)
        var emitted = 0
        for i in 0..<count {
            let angle = baseAngle + step * Float(i)
            if pool.spawnLinear(origin: origin, angle: angle, speed: speed, radius: radius, tag: tag) {
                emitted += 1
            }
        }
        return emitted
    }

    /// 2. Multi-Arm Spiral: `arms` streams rotating smoothly at `angularVelocity` (rad/s).
    @discardableResult
    public static func emitMultiArmSpiral(
        into pool: inout BulletPool,
        origin: SIMD2<Float>,
        arms: Int,
        speed: Float,
        baseAngle: Float,
        angularVelocity: Float,
        time: Float,
        radius: Float = 5.0,
        tag: UInt8 = 2
    ) -> Int {
        guard arms > 0 else { return 0 }
        let armStep = twoPi / Float(arms)
        let rot = baseAngle + angularVelocity * time
        var emitted = 0
        for k in 0..<arms {
            let angle = rot + armStep * Float(k)
            if pool.spawnLinear(origin: origin, angle: angle, speed: speed, radius: radius, tag: tag) {
                emitted += 1
            }
        }
        return emitted
    }

    /// 3. Aimed Fan Spread: `count` bullets symmetrically spanning `totalArc` centered on `target`.
    @discardableResult
    public static func emitAimedFan(
        into pool: inout BulletPool,
        origin: SIMD2<Float>,
        target: SIMD2<Float>,
        count: Int,
        totalArc: Float,
        speed: Float,
        radius: Float = 5.0,
        tag: UInt8 = 3
    ) -> Int {
        guard count > 0 else { return 0 }
        let delta = target - origin
        let aimAngle = atan2(delta.y, delta.x)
        var emitted = 0
        if count == 1 {
            return pool.spawnLinear(origin: origin, angle: aimAngle, speed: speed, radius: radius, tag: tag) ? 1 : 0
        }
        let start = aimAngle - totalArc * 0.5
        let step = totalArc / Float(count - 1)
        for i in 0..<count {
            let angle = start + step * Float(i)
            if pool.spawnLinear(origin: origin, angle: angle, speed: speed, radius: radius, tag: tag) {
                emitted += 1
            }
        }
        return emitted
    }

    /// 4. Sine-Wave Ribbon: bullets traveling forward while oscillating laterally around the axis.
    @discardableResult
    public static func emitSineRibbon(
        into pool: inout BulletPool,
        origin: SIMD2<Float>,
        count: Int,
        baseAngle: Float,
        speed: Float,
        lateralAmp: Float,
        lateralFreq: Float,
        phaseStep: Float = Float.pi,
        radius: Float = 5.0,
        tag: UInt8 = 4
    ) -> Int {
        guard count > 0 else { return 0 }
        var emitted = 0
        for i in 0..<count {
            let phase = Float(i) * phaseStep
            if pool.spawnSineRibbon(
                origin: origin,
                angle: baseAngle,
                speed: speed,
                lateralAmp: lateralAmp,
                lateralFreq: lateralFreq,
                lateralPhase: phase,
                radius: radius,
                tag: tag
            ) {
                emitted += 1
            }
        }
        return emitted
    }

    /// 5. Rose / Petal Burst: radial burst whose speed follows `baseSpeed + speedAmp * cos(petals * theta)`.
    @discardableResult
    public static func emitRoseBurst(
        into pool: inout BulletPool,
        origin: SIMD2<Float>,
        count: Int,
        petals: Int,
        baseSpeed: Float,
        speedAmp: Float,
        baseAngle: Float = 0,
        radius: Float = 5.0,
        tag: UInt8 = 5
    ) -> Int {
        guard count > 0 else { return 0 }
        let step = twoPi / Float(count)
        var emitted = 0
        for i in 0..<count {
            let localTheta = step * Float(i)
            let speed = max(20.0, baseSpeed + speedAmp * cos(Float(petals) * localTheta))
            let angle = baseAngle + localTheta
            if pool.spawnLinear(origin: origin, angle: angle, speed: speed, radius: radius, tag: tag) {
                emitted += 1
            }
        }
        return emitted
    }
}

// MARK: - Spatial Density & Dodge-Corridor Analyzer

public struct CorridorReport: Equatable {
    public let peakSimultaneousBullets: Int
    public let bulletsOnRing: Int
    public let minGapWidth: Float
    public let maxGapWidth: Float
    public let playerDiameter: Float
    public let safetyRatio: Float
    public let isFair: Bool
}

public struct DodgeCorridorAnalyzer {
    /// Inspects all active bullets lying inside the annular ring `[ringRadius - bandHalfWidth, ringRadius + bandHalfWidth]`
    /// around `center`, computes edge-to-edge angular corridor gaps at `ringRadius`, and checks whether
    /// the widest and tightest gaps clear `playerHitboxRadius * 2` cleanly.
    public static func analyzeRing(
        pool: BulletPool,
        center: SIMD2<Float> = .zero,
        ringRadius: Float,
        bandHalfWidth: Float = 14.0,
        playerHitboxRadius: Float = 5.0,
        fairnessMultiplier: Float = 2.0
    ) -> CorridorReport {
        var entries: [(angle: Float, radius: Float)] = []
        let rMin = max(0, ringRadius - bandHalfWidth)
        let rMax = ringRadius + bandHalfWidth

        for i in 0..<pool.activeCount {
            let b = pool.storage[i]
            let d = b.position - center
            let dist = simd_length(d)
            if dist >= rMin && dist <= rMax {
                var a = atan2(d.y, d.x)
                if a < 0 { a += PatternEmitter.twoPi }
                entries.append((a, b.radius))
            }
        }

        let playerDiameter = playerHitboxRadius * 2.0
        guard entries.count >= 2 else {
            let openArc = PatternEmitter.twoPi * ringRadius - (entries.first.map { $0.radius * 2.0 } ?? 0)
            return CorridorReport(
                peakSimultaneousBullets: pool.peakActive,
                bulletsOnRing: entries.count,
                minGapWidth: openArc,
                maxGapWidth: openArc,
                playerDiameter: playerDiameter,
                safetyRatio: openArc / max(0.001, playerDiameter),
                isFair: openArc >= playerDiameter * fairnessMultiplier
            )
        }

        entries.sort { $0.angle < $1.angle }
        var minGap = Float.greatestFiniteMagnitude
        var maxGap: Float = -Float.greatestFiniteMagnitude

        for i in 0..<entries.count {
            let nextIdx = (i + 1) % entries.count
            var dTheta = entries[nextIdx].angle - entries[i].angle
            if i == entries.count - 1 {
                dTheta += PatternEmitter.twoPi
            }
            let arcCenterDist = ringRadius * dTheta
            let edgeGap = arcCenterDist - entries[i].radius - entries[nextIdx].radius
            if edgeGap < minGap { minGap = edgeGap }
            if edgeGap > maxGap { maxGap = edgeGap }
        }

        let ratio = minGap / max(0.001, playerDiameter)
        // A pattern is fair if its tightest corridor gap clears the player hitbox diameter with margin
        // (and for impossible walls where bullets overlap, maxGap <= playerDiameter or minGap <= 0).
        let fair = minGap >= playerDiameter * fairnessMultiplier
        return CorridorReport(
            peakSimultaneousBullets: pool.peakActive,
            bulletsOnRing: entries.count,
            minGapWidth: minGap,
            maxGapWidth: maxGap,
            playerDiameter: playerDiameter,
            safetyRatio: ratio,
            isFair: fair
        )
    }
}
