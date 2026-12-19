import Foundation

public enum StatKind: String, CaseIterable, Hashable {
    case attack
    case defense
    case moveSpeed
    case critChance
    case maxHP
}

public struct StatBounds {
    public let min: Double
    public let max: Double

    public init(min: Double, max: Double) {
        self.min = min
        self.max = max
    }

    public func clamp(_ value: Double) -> Double {
        if value < min { return min }
        if value > max { return max }
        return value
    }
}

public enum StatModifierOp {
    case flatAdd(Double)
    case percentAdd(Double)
    case multiplicative(Double)
}

public struct StatModifier {
    public let stat: StatKind
    public let op: StatModifierOp
    public let scalesWithStacks: Bool

    public init(stat: StatKind, op: StatModifierOp, scalesWithStacks: Bool = true) {
        self.stat = stat
        self.op = op
        self.scalesWithStacks = scalesWithStacks
    }
}

public enum StackPolicy {
    case refreshDuration
    case stackIntensity(maxStacks: Int, refreshDuration: Bool)
    case extendDuration(maxDuration: Double)
    case independentInstances(maxInstances: Int)
}

public enum EffectTag: String, Hashable {
    case buff
    case debuff
    case poison
    case burn
    case bleed
    case slow
    case stun
    case magic
    case undispellable
}

public struct TickSpec {
    public let interval: Double
    public let hpDeltaPerStack: Double

    public init(interval: Double, hpDeltaPerStack: Double) {
        self.interval = interval
        self.hpDeltaPerStack = hpDeltaPerStack
    }
}

public struct StatusDefinition {
    public let id: String
    public let duration: Double
    public let policy: StackPolicy
    public let tags: Set<EffectTag>
    public let modifiers: [StatModifier]
    public let tick: TickSpec?
    public let cleansePriority: Int

    public init(
        id: String,
        duration: Double,
        policy: StackPolicy,
        tags: Set<EffectTag>,
        modifiers: [StatModifier] = [],
        tick: TickSpec? = nil,
        cleansePriority: Int = 0
    ) {
        self.id = id
        self.duration = duration
        self.policy = policy
        self.tags = tags
        self.modifiers = modifiers
        self.tick = tick
        self.cleansePriority = cleansePriority
    }
}

public struct ActiveStatus {
    public let instanceID: UInt64
    public let defID: String
    public var remaining: Double
    public var stacks: Int
    public var tickAccumulator: Double
}

public struct TickEvent {
    public let defID: String
    public let instanceID: UInt64
    public let hpDelta: Double
    public let stacks: Int
    public let elapsedTime: Double
}

public enum ApplyResult: Equatable {
    case applied(UInt64)
    case refreshed(UInt64)
    case stacked(UInt64, Int)
    case extended(UInt64, Double)
    case immune
    case unknown
}

public struct StatusSystem {
    public var baseStats: [StatKind: Double]
    public var bounds: [StatKind: StatBounds]
    public var hp: Double
    public var immunities: Set<EffectTag>
    public private(set) var catalog: [String: StatusDefinition]
    public private(set) var active: [ActiveStatus] = []
    public private(set) var elapsedTime: Double = 0.0
    private var nextInstanceID: UInt64 = 1
    private static let epsilon: Double = 1e-9

    public init(
        baseStats: [StatKind: Double],
        bounds: [StatKind: StatBounds] = StatusSystem.defaultBounds,
        hp: Double? = nil,
        immunities: Set<EffectTag> = [],
        definitions: [StatusDefinition] = []
    ) {
        self.baseStats = baseStats
        self.bounds = bounds
        let initialMaxHP = baseStats[.maxHP] ?? 100.0
        self.hp = hp ?? initialMaxHP
        self.immunities = immunities
        var map: [String: StatusDefinition] = [:]
        for def in definitions {
            map[def.id] = def
        }
        self.catalog = map
    }

    public static let defaultBounds: [StatKind: StatBounds] = [
        .attack: StatBounds(min: 1.0, max: 10000.0),
        .defense: StatBounds(min: 0.0, max: 2000.0),
        .moveSpeed: StatBounds(min: 0.2, max: 3.0),
        .critChance: StatBounds(min: 0.0, max: 1.0),
        .maxHP: StatBounds(min: 1.0, max: 100000.0)
    ]

    public mutating func register(_ def: StatusDefinition) {
        catalog[def.id] = def
    }

    @discardableResult
    public mutating func apply(_ defID: String) -> ApplyResult {
        guard let def = catalog[defID] else { return .unknown }
        if !def.tags.isDisjoint(with: immunities) {
            return .immune
        }

        switch def.policy {
        case .refreshDuration:
            if let idx = active.firstIndex(where: { $0.defID == defID }) {
                active[idx].remaining = max(active[idx].remaining, def.duration)
                return .refreshed(active[idx].instanceID)
            }
            return insertNew(def)

        case .stackIntensity(let maxStacks, let refreshDuration):
            if let idx = active.firstIndex(where: { $0.defID == defID }) {
                let cappedMax = max(1, maxStacks)
                active[idx].stacks = min(cappedMax, active[idx].stacks + 1)
                if refreshDuration {
                    active[idx].remaining = max(active[idx].remaining, def.duration)
                }
                return .stacked(active[idx].instanceID, active[idx].stacks)
            }
            return insertNew(def)

        case .extendDuration(let maxDuration):
            if let idx = active.firstIndex(where: { $0.defID == defID }) {
                let cap = max(def.duration, maxDuration)
                active[idx].remaining = min(cap, active[idx].remaining + def.duration)
                return .extended(active[idx].instanceID, active[idx].remaining)
            }
            return insertNew(def)

        case .independentInstances(let maxInstances):
            let cap = max(1, maxInstances)
            let existingIndices = active.indices.filter { active[$0].defID == defID }
            if existingIndices.count >= cap {
                // Evict the instance closest to expiring (deterministic tie-break by instanceID).
                if let evictIdx = existingIndices.min(by: {
                    if abs(active[$0].remaining - active[$1].remaining) > Self.epsilon {
                        return active[$0].remaining < active[$1].remaining
                    }
                    return active[$0].instanceID < active[$1].instanceID
                }) {
                    active.remove(at: evictIdx)
                }
            }
            return insertNew(def)
        }
    }

    private mutating func insertNew(_ def: StatusDefinition) -> ApplyResult {
        let id = nextInstanceID
        nextInstanceID += 1
        active.append(ActiveStatus(
            instanceID: id,
            defID: def.id,
            remaining: def.duration,
            stacks: 1,
            tickAccumulator: 0.0
        ))
        return .applied(id)
    }

    @discardableResult
    public mutating func step(dt: Double) -> [TickEvent] {
        guard dt > 0 else { return [] }
        let startTime = elapsedTime
        elapsedTime += dt
        var events: [TickEvent] = []
        let currentMaxHP = computedStat(.maxHP)

        for i in active.indices {
            guard let def = catalog[active[i].defID] else { continue }
            let effectiveDt = min(dt, max(0.0, active[i].remaining))

            if let tick = def.tick, tick.interval > Self.epsilon, effectiveDt > 0 {
                active[i].tickAccumulator += effectiveDt
                while active[i].tickAccumulator + Self.epsilon >= tick.interval {
                    active[i].tickAccumulator = max(0.0, active[i].tickAccumulator - tick.interval)
                    let delta = tick.hpDeltaPerStack * Double(active[i].stacks)
                    hp = min(currentMaxHP, max(0.0, hp + delta))
                    let eventTime = startTime + effectiveDt - active[i].tickAccumulator
                    events.append(TickEvent(
                        defID: active[i].defID,
                        instanceID: active[i].instanceID,
                        hpDelta: delta,
                        stacks: active[i].stacks,
                        elapsedTime: eventTime
                    ))
                }
            }

            active[i].remaining -= dt
        }

        active.removeAll { $0.remaining <= Self.epsilon }

        // Re-clamp HP if a maxHP buff expired.
        let postMaxHP = computedStat(.maxHP)
        if hp > postMaxHP {
            hp = postMaxHP
        }
        return events
    }

    public func computedStat(_ stat: StatKind) -> Double {
        let base = baseStats[stat] ?? 0.0
        var flatSum = 0.0
        var percentAddSum = 0.0
        var multProduct = 1.0

        for status in active {
            guard let def = catalog[status.defID] else { continue }
            for mod in def.modifiers where mod.stat == stat {
                let scale = mod.scalesWithStacks ? Double(status.stacks) : 1.0
                switch mod.op {
                case .flatAdd(let v):
                    flatSum += v * scale
                case .percentAdd(let p):
                    percentAddSum += p * scale
                case .multiplicative(let m):
                    multProduct *= mod.scalesWithStacks ? pow(m, scale) : m
                }
            }
        }

        let additiveStage = (base + flatSum) * max(0.0, 1.0 + percentAddSum)
        let raw = additiveStage * multProduct
        if let bound = bounds[stat] {
            return bound.clamp(raw)
        }
        return raw
    }

    @discardableResult
    public mutating func cleanse(
        targetTag: EffectTag = .debuff,
        maxRemove: Int = 1,
        requiredTag: EffectTag? = nil
    ) -> [String] {
        guard maxRemove > 0 else { return [] }
        let candidates = active.filter { status in
            guard let def = catalog[status.defID] else { return false }
            if def.tags.contains(.undispellable) { return false }
            if !def.tags.contains(targetTag) { return false }
            if targetTag == .debuff && def.tags.contains(.buff) { return false }
            if let req = requiredTag, !def.tags.contains(req) { return false }
            return true
        }

        let sorted = candidates.sorted { lhs, rhs in
            let lPrio = catalog[lhs.defID]?.cleansePriority ?? 0
            let rPrio = catalog[rhs.defID]?.cleansePriority ?? 0
            if lPrio != rPrio { return lPrio > rPrio }
            if abs(lhs.remaining - rhs.remaining) > Self.epsilon {
                return lhs.remaining > rhs.remaining
            }
            return lhs.instanceID < rhs.instanceID
        }

        let toRemoveIDs = Set(sorted.prefix(maxRemove).map { $0.instanceID })
        let removedNames = sorted.prefix(maxRemove).map { $0.defID }
        active.removeAll { toRemoveIDs.contains($0.instanceID) }
        return removedNames
    }

    public func activeCount(of defID: String) -> Int {
        active.reduce(0) { $0 + ($1.defID == defID ? 1 : 0) }
    }

    public func totalStacks(of defID: String) -> Int {
        active.reduce(0) { $0 + ($1.defID == defID ? $1.stacks : 0) }
    }

    public func stateHash() -> UInt64 {
        var h: UInt64 = 14695981039346656037
        func mix(_ v: UInt64) {
            h ^= v
            h = h &* 1099511628211
        }
        func mixDouble(_ d: Double) {
            mix(UInt64(bitPattern: Int64((d * 1_000_000.0).rounded())))
        }
        mixDouble(hp)
        mixDouble(elapsedTime)
        mix(UInt64(active.count))
        for s in active {
            mix(s.instanceID)
            for b in s.defID.utf8 { mix(UInt64(b)) }
            mix(UInt64(s.stacks))
            mixDouble(s.remaining)
            mixDouble(s.tickAccumulator)
        }
        for stat in StatKind.allCases {
            mixDouble(computedStat(stat))
        }
        return h
    }
}

public struct SplitMix64 {
    private var state: UInt64
    public init(seed: UInt64) { self.state = seed }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    public mutating func nextUnit() -> Double {
        Double(nextUInt64() >> 11) * (1.0 / Double(1 << 53))
    }
}
