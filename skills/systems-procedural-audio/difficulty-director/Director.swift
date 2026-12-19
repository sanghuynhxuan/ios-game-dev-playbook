import Foundation

struct PCG32: RandomNumberGenerator {
    private var state: UInt64 = 0, inc: UInt64 = 0
    init(seed: UInt64, stream: UInt64 = 54) { inc = (stream << 1) | 1; _ = nextU32(); state &+= seed; _ = nextU32() }
    mutating func nextU32() -> UInt32 {
        let old = state; state = old &* 6364136223846793005 &+ inc
        let x = UInt32(truncatingIfNeeded: ((old >> 18) ^ old) >> 27), r = UInt32(truncatingIfNeeded: old >> 59)
        return (x >> r) | (x << ((~r &+ 1) & 31))
    }
    mutating func next() -> UInt64 { (UInt64(nextU32()) << 32) | UInt64(nextU32()) }
    mutating func below(_ n: Int) -> Int { let b = UInt32(n), t = (0 &- b) % b; while true { let r = nextU32(); if r >= t { return Int(r % b) } } }
    mutating func unit() -> Double { Double(next() >> 11) * (1.0 / 9007199254740992.0) }
}

extension PCG32 { mutating func normal() -> Double { sqrt(-2 * log(max(unit(), 1e-12))) * cos(2 * .pi * unit()) } }

/// What the player did in one finished encounter. The director only ever sees finished encounters.
struct EncounterResult { let hpLostFraction: Double; let died: Bool }

/// The ONLY things difficulty may change. Damage, hit chance, aim, enemy health and speed are constants on purpose:
/// players notice (and resent) hidden cheating, and a rule table that cannot express it cannot ship it.
struct Knobs {
    let spawnMultiplier: Double       // how many enemies appear
    let breatherSeconds: Double       // pause between waves
    let healthDropChance: Double      // chance an enemy drops a heal
    let enemyDamageMultiplier = 1.0
    let playerHitChance = 1.0
}

struct Director {
    var level = 1.0                           // 1.0 is the designed baseline
    let minLevel = 0.7, maxLevel = 1.3        // hard rails
    let maxStepUp = 0.03, maxStepDown = 0.05  // easing is allowed to be quicker than hardening
    let targetStress = 0.5, deadZone = 0.08, gain = 0.5
    let windowSize = 5
    private(set) var window: [EncounterResult] = []
    private(set) var deathStreak = 0

    /// Stress score of one encounter in 0...1: how much HP was lost, with a floor if the player died.
    static func stress(_ r: EncounterResult) -> Double { r.died ? max(0.9, r.hpLostFraction) : r.hpLostFraction }

    var smoothedStress: Double { window.isEmpty ? targetStress : window.map(Director.stress).reduce(0, +) / Double(window.count) }

    /// Call between encounters. Returns the level for the NEXT encounter. Never called mid fight.
    mutating func encounterFinished(_ r: EncounterResult) -> Double {
        window.append(r); if window.count > windowSize { window.removeFirst() }
        deathStreak = r.died ? deathStreak + 1 : 0
        let error = targetStress - smoothedStress             // positive: too easy, negative: too hard
        var step = abs(error) < deadZone ? 0 : gain * error
        if deathStreak >= 3 { step = min(step, -0.05) }        // rubber band: three deaths in a row always eases
        step = min(maxStepUp, max(-maxStepDown, step))
        level = min(maxLevel, max(minLevel, level + step))
        return level
    }

    var knobs: Knobs { Knobs(spawnMultiplier: level, breatherSeconds: 6 / level, healthDropChance: min(0.5, 0.2 / level)) }
}

/// A stand in for a real player. skill in 0...1.
func playEncounter(skill: Double, level: Double, rng: inout PCG32) -> EncounterResult {
    let stress = min(1, max(0, 0.35 + 0.9 * (level - 1) + 0.6 * (0.5 - skill) + 0.08 * rng.normal()))
    return EncounterResult(hpLostFraction: stress, died: stress > 0.85)
}

/// Level at which a skill's expected stress equals the target (ignoring clamps).
func equilibrium(skill: Double, target: Double = 0.5) -> Double { 1 + (target - 0.35 - 0.6 * (0.5 - skill)) / 0.9 }

func simulate(skill: Double, encounters: Int, seed: UInt64) -> (levels: [Double], stress: [Double]) {
    var rng = PCG32(seed: seed), d = Director(), lv: [Double] = [], st: [Double] = []
    for _ in 0..<encounters {
        let r = playEncounter(skill: skill, level: d.level, rng: &rng)
        st.append(Director.stress(r)); lv.append(d.encounterFinished(r))
    }
    return (lv, st)
}
