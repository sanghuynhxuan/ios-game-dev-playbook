import Foundation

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

    public mutating func nextUnit() -> Double {
        Double(nextUInt64() >> 11) * (1.0 / Double(1 << 53))
    }
}

public enum MitigationModel {
    /// Hyperbolic armor: mitigation = armor / (armor + K).
    /// Every +K armor adds exactly +100% base EHP linearly.
    case hyperbolic(k: Double)
    /// Naive linear % reduction: mitigation = min(maxReduction, armor * perPoint).
    /// EHP grows hyperbolically and diverges toward infinity as mitigation approaches 1.0.
    case linearPercent(perPoint: Double, maxReduction: Double)
}

public struct ArmorPenetration {
    public let flat: Double
    public let percent: Double

    public init(flat: Double = 0.0, percent: Double = 0.0) {
        self.flat = max(0.0, flat)
        self.percent = min(1.0, max(0.0, percent))
    }

    public static let none = ArmorPenetration()
}

public enum Element: String, CaseIterable, Hashable {
    case physical
    case fire
    case ice
    case lightning
    case poison
}

public struct ResistanceProfile {
    public var values: [Element: Double]
    public var minResistance: Double
    public var maxResistance: Double

    public init(
        values: [Element: Double] = [:],
        minResistance: Double = -1.0,
        maxResistance: Double = 0.75
    ) {
        self.values = values
        self.minResistance = minResistance
        self.maxResistance = maxResistance
    }

    public func multiplier(for element: Element) -> Double {
        let raw = values[element] ?? 0.0
        let clamped = min(maxResistance, max(minResistance, raw))
        return 1.0 - clamped
    }
}

public struct CritSpec {
    public let chance: Double
    public let multiplier: Double

    public init(chance: Double = 0.0, multiplier: Double = 2.0) {
        self.chance = min(1.0, max(0.0, chance))
        self.multiplier = max(1.0, multiplier)
    }

    public static let none = CritSpec(chance: 0.0, multiplier: 1.0)

    /// Exact analytic expected damage multiplier: 1 + chance * (multiplier - 1).
    public var expectedMultiplier: Double {
        1.0 + chance * (multiplier - 1.0)
    }
}

public struct DefenderState {
    public var hp: Double
    public var maxHP: Double
    public var shield: Double
    public var armor: Double
    public var resistances: ResistanceProfile

    public init(
        hp: Double,
        maxHP: Double? = nil,
        shield: Double = 0.0,
        armor: Double = 0.0,
        resistances: ResistanceProfile = ResistanceProfile()
    ) {
        self.hp = hp
        self.maxHP = maxHP ?? hp
        self.shield = max(0.0, shield)
        self.armor = armor
        self.resistances = resistances
    }
}

public struct HitInput {
    public let rawDamage: Double
    public let element: Element
    public let armorPen: ArmorPenetration
    public let crit: CritSpec
    public let minChipDamage: Double
    public let armorApplies: Bool

    public init(
        rawDamage: Double,
        element: Element = .physical,
        armorPen: ArmorPenetration = .none,
        crit: CritSpec = .none,
        minChipDamage: Double = 1.0,
        armorApplies: Bool? = nil
    ) {
        self.rawDamage = max(0.0, rawDamage)
        self.element = element
        self.armorPen = armorPen
        self.crit = crit
        self.minChipDamage = max(0.0, minChipDamage)
        self.armorApplies = armorApplies ?? (element == .physical)
    }
}

public struct HitOutcome {
    public let didCrit: Bool
    public let effectiveArmor: Double
    public let armorMultiplier: Double
    public let elementMultiplier: Double
    public let mitigatedDamage: Double
    public let shieldAbsorbed: Double
    public let hpDamage: Double
    public let remainingShield: Double
    public let remainingHP: Double
}

public struct DamageEngine {
    public let model: MitigationModel
    public let minEffectiveArmor: Double

    public init(model: MitigationModel, minEffectiveArmor: Double = 0.0) {
        self.model = model
        self.minEffectiveArmor = minEffectiveArmor
    }

    /// Documented penetration order: flat reduction first, then percentage reduction on positive armor,
    /// finally clamped at `minEffectiveArmor`.
    public func effectiveArmor(baseArmor: Double, pen: ArmorPenetration) -> Double {
        let afterFlat = baseArmor - pen.flat
        let afterPercent = afterFlat > 0.0 ? afterFlat * (1.0 - pen.percent) : afterFlat
        return max(minEffectiveArmor, afterPercent)
    }

    public func damageMultiplier(effectiveArmor armor: Double) -> Double {
        switch model {
        case .hyperbolic(let k):
            let safeK = max(1e-6, k)
            if armor >= 0.0 {
                return safeK / (armor + safeK)
            } else {
                // Symmetric negative armor amplification capped below 2.0x.
                return 2.0 - safeK / (safeK - armor)
            }
        case .linearPercent(let perPoint, let maxReduction):
            let cap = min(0.999999, max(0.0, maxReduction))
            let dr = min(cap, max(-1.0, armor * perPoint))
            return 1.0 - dr
        }
    }

    public func mitigationFraction(effectiveArmor armor: Double) -> Double {
        1.0 - damageMultiplier(effectiveArmor: armor)
    }

    public func effectiveHP(baseHP: Double, armor: Double) -> Double {
        let mult = max(1e-6, damageMultiplier(effectiveArmor: armor))
        return baseHP / mult
    }

    public func expectedDamage(hit: HitInput, defender: DefenderState) -> Double {
        guard hit.rawDamage > 0.0 else { return 0.0 }
        let effArmor = hit.armorApplies ? effectiveArmor(baseArmor: defender.armor, pen: hit.armorPen) : 0.0
        let armorMult = hit.armorApplies ? damageMultiplier(effectiveArmor: effArmor) : 1.0
        let elemMult = defender.resistances.multiplier(for: hit.element)

        let baseScaled = hit.rawDamage * armorMult * elemMult
        let nonCritDmg = max(hit.minChipDamage, baseScaled)
        let critDmg = max(hit.minChipDamage, baseScaled * hit.crit.multiplier)
        return (1.0 - hit.crit.chance) * nonCritDmg + hit.crit.chance * critDmg
    }

    @discardableResult
    public func resolveHit(
        hit: HitInput,
        defender: inout DefenderState,
        rng: inout SplitMix64
    ) -> HitOutcome {
        let didCrit = hit.crit.chance > 0.0 && (rng.nextUnit() < hit.crit.chance)
        let effArmor = hit.armorApplies ? effectiveArmor(baseArmor: defender.armor, pen: hit.armorPen) : 0.0
        let armorMult = hit.armorApplies ? damageMultiplier(effectiveArmor: effArmor) : 1.0
        let elemMult = defender.resistances.multiplier(for: hit.element)

        let mitigated: Double
        if hit.rawDamage <= 0.0 {
            mitigated = 0.0
        } else {
            let critMult = didCrit ? hit.crit.multiplier : 1.0
            let scaled = hit.rawDamage * armorMult * elemMult * critMult
            mitigated = max(hit.minChipDamage, scaled)
        }

        let absorbed = min(defender.shield, mitigated)
        defender.shield -= absorbed
        let overflow = mitigated - absorbed
        let hpDmg = min(defender.hp, overflow)
        defender.hp -= hpDmg

        return HitOutcome(
            didCrit: didCrit,
            effectiveArmor: effArmor,
            armorMultiplier: armorMult,
            elementMultiplier: elemMult,
            mitigatedDamage: mitigated,
            shieldAbsorbed: absorbed,
            hpDamage: hpDmg,
            remainingShield: defender.shield,
            remainingHP: defender.hp
        )
    }
}
