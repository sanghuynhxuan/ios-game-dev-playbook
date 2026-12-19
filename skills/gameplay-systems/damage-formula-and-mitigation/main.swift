import Foundation

func dumpCurveData() {
    let armorSteps = stride(from: 0.0, through: 400.0, by: 5.0).map { $0 }
    let eK50 = DamageEngine(model: .hyperbolic(k: 50.0))
    let eK100 = DamageEngine(model: .hyperbolic(k: 100.0))
    let eK200 = DamageEngine(model: .hyperbolic(k: 200.0))
    let eLin = DamageEngine(model: .linearPercent(perPoint: 0.0045, maxReduction: 0.95))

    func fmtArr(_ vals: [Double]) -> String {
        "[" + vals.map { String(format: "%.6f", $0) }.joined(separator: ",") + "]"
    }

    let dr50 = armorSteps.map { eK50.mitigationFraction(effectiveArmor: $0) * 100.0 }
    let dr100 = armorSteps.map { eK100.mitigationFraction(effectiveArmor: $0) * 100.0 }
    let dr200 = armorSteps.map { eK200.mitigationFraction(effectiveArmor: $0) * 100.0 }
    let drLin = armorSteps.map { eLin.mitigationFraction(effectiveArmor: $0) * 100.0 }

    let ehp50 = armorSteps.map { eK50.effectiveHP(baseHP: 1.0, armor: $0) }
    let ehp100 = armorSteps.map { eK100.effectiveHP(baseHP: 1.0, armor: $0) }
    let ehp200 = armorSteps.map { eK200.effectiveHP(baseHP: 1.0, armor: $0) }
    let ehpLin = armorSteps.map { eLin.effectiveHP(baseHP: 1.0, armor: $0) }

    print("{")
    print("  \"armor\": \(fmtArr(armorSteps)),")
    print("  \"dr_k50\": \(fmtArr(dr50)),")
    print("  \"dr_k100\": \(fmtArr(dr100)),")
    print("  \"dr_k200\": \(fmtArr(dr200)),")
    print("  \"dr_linear\": \(fmtArr(drLin)),")
    print("  \"ehp_k50\": \(fmtArr(ehp50)),")
    print("  \"ehp_k100\": \(fmtArr(ehp100)),")
    print("  \"ehp_k200\": \(fmtArr(ehp200)),")
    print("  \"ehp_linear\": \(fmtArr(ehpLin))")
    print("}")
}

if CommandLine.arguments.contains("--dump") {
    dumpCurveData()
    exit(0)
}

var passed = 0
var failed = 0

func check(_ cond: Bool, _ msg: String) {
    if cond {
        passed += 1
    } else {
        failed += 1
        print("FAIL: \(msg)")
    }
}

func approx(_ a: Double, _ b: Double, tol: Double = 1e-6) -> Bool {
    abs(a - b) <= tol
}

// 1. Zero armor yields 100% damage and 1.0x EHP
do {
    let eng = DamageEngine(model: .hyperbolic(k: 100.0))
    let mult = eng.damageMultiplier(effectiveArmor: 0.0)
    let ehp = eng.effectiveHP(baseHP: 500.0, armor: 0.0)
    check(approx(mult, 1.0) && approx(ehp, 500.0), "zero armor yields 100% damage and 1.0x EHP")
}

// 2. Armor == K yields exact 50% mitigation and 2.0x EHP
do {
    let eng = DamageEngine(model: .hyperbolic(k: 100.0))
    let dr = eng.mitigationFraction(effectiveArmor: 100.0)
    let ehp = eng.effectiveHP(baseHP: 500.0, armor: 100.0)
    check(approx(dr, 0.50) && approx(ehp, 1000.0), "armor == K gives exact 50% DR and 2.0x EHP")
}

// 3. Hyperbolic EHP grows strictly linearly (+100% base HP per +K armor)
do {
    let k = 100.0
    let eng = DamageEngine(model: .hyperbolic(k: k))
    let baseHP = 1000.0
    let ehp0 = eng.effectiveHP(baseHP: baseHP, armor: 0.0)
    let ehp1 = eng.effectiveHP(baseHP: baseHP, armor: 100.0)
    let ehp2 = eng.effectiveHP(baseHP: baseHP, armor: 200.0)
    let ehp3 = eng.effectiveHP(baseHP: baseHP, armor: 300.0)
    let d1 = ehp1 - ehp0
    let d2 = ehp2 - ehp1
    let d3 = ehp3 - ehp2
    check(
        approx(d1, baseHP) && approx(d2, baseHP) && approx(d3, baseHP),
        "hyperbolic EHP increments by exact +1000 per +K armor (d1=\(d1), d2=\(d2), d3=\(d3))"
    )
}

// 4. Naive linear %DR diverges sharply as mitigation approaches 100%
do {
    let linear = DamageEngine(model: .linearPercent(perPoint: 0.0045, maxReduction: 0.95))
    let gainEarly = linear.effectiveHP(baseHP: 1000.0, armor: 100.0) - linear.effectiveHP(baseHP: 1000.0, armor: 0.0)
    // At 200 armor: 90% DR -> 10x EHP. At 211 armor (~95% cap): 20x EHP!
    let ehpAt200 = linear.effectiveHP(baseHP: 1000.0, armor: 200.0)
    let ehpAt220 = linear.effectiveHP(baseHP: 1000.0, armor: 220.0)
    let gainLate = ehpAt220 - ehpAt200
    check(
        approx(ehpAt200, 10000.0, tol: 1e-3) && approx(ehpAt220, 20000.0, tol: 1e-3) && gainLate > gainEarly * 10.0,
        "linear %DR explodes nonlinearly near cap (early +100 armor=\(gainEarly), late +20 armor=\(gainLate))"
    )
}

// 5. Flat then percentage armor penetration reduces effective armor in documented order and respects floor
do {
    let eng = DamageEngine(model: .hyperbolic(k: 100.0), minEffectiveArmor: 0.0)
    // 200 base -> -40 flat = 160 -> * (1 - 0.25) = 120
    let eff1 = eng.effectiveArmor(baseArmor: 200.0, pen: ArmorPenetration(flat: 40.0, percent: 0.25))
    // Over-penetration clamped cleanly at floor 0.0
    let eff2 = eng.effectiveArmor(baseArmor: 30.0, pen: ArmorPenetration(flat: 80.0, percent: 0.50))
    check(approx(eff1, 120.0) && approx(eff2, 0.0), "flat then % armor pen gives 120 and floors at 0 (got \(eff1), \(eff2))")
}

// 6. Elemental resistance and weakness scale accurately and respect resistance cap/floor
do {
    let profile = ResistanceProfile(
        values: [.fire: 0.40, .ice: -0.50, .lightning: 0.95, .poison: -2.0],
        minResistance: -1.0,
        maxResistance: 0.75
    )
    let eng = DamageEngine(model: .hyperbolic(k: 100.0))
    var def = DefenderState(hp: 1000.0, armor: 200.0, resistances: profile)
    var rng = SplitMix64(seed: 1)

    let fireOut = eng.resolveHit(hit: HitInput(rawDamage: 100.0, element: .fire), defender: &def, rng: &rng)
    let iceOut = eng.resolveHit(hit: HitInput(rawDamage: 100.0, element: .ice), defender: &def, rng: &rng)
    let lightOut = eng.resolveHit(hit: HitInput(rawDamage: 100.0, element: .lightning), defender: &def, rng: &rng)
    let poisOut = eng.resolveHit(hit: HitInput(rawDamage: 100.0, element: .poison), defender: &def, rng: &rng)

    check(
        approx(fireOut.mitigatedDamage, 60.0) &&
        approx(iceOut.mitigatedDamage, 150.0) &&
        approx(lightOut.mitigatedDamage, 25.0) &&
        approx(poisOut.mitigatedDamage, 200.0),
        "elemental scaling respects +40% res (60), -50% weak (150), +75% cap (25), and -100% floor (200)"
    )
}

// 7. Shield absorbs partial hit cleanly and overflows excess damage to HP
do {
    let eng = DamageEngine(model: .hyperbolic(k: 100.0))
    var def = DefenderState(hp: 100.0, shield: 30.0, armor: 100.0) // 50% DR
    var rng = SplitMix64(seed: 7)
    // 100 raw -> 50 mitigated -> 30 absorbed by shield -> 20 HP damage -> shield=0, HP=80
    let out = eng.resolveHit(hit: HitInput(rawDamage: 100.0, element: .physical), defender: &def, rng: &rng)
    check(
        approx(out.mitigatedDamage, 50.0) &&
        approx(out.shieldAbsorbed, 30.0) &&
        approx(out.hpDamage, 20.0) &&
        approx(def.shield, 0.0) &&
        approx(def.hp, 80.0),
        "shield absorbs 30 and overflows exact 20 damage to HP (remShield=\(def.shield), remHP=\(def.hp))"
    )
}

// 8. Shield fully absorbs small hit leaving HP untouched
do {
    let eng = DamageEngine(model: .hyperbolic(k: 100.0))
    var def = DefenderState(hp: 100.0, shield: 40.0, armor: 100.0)
    var rng = SplitMix64(seed: 9)
    let out = eng.resolveHit(hit: HitInput(rawDamage: 50.0), defender: &def, rng: &rng) // 25 mitigated
    check(
        approx(out.shieldAbsorbed, 25.0) && approx(out.hpDamage, 0.0) && approx(def.shield, 15.0) && approx(def.hp, 100.0),
        "shield fully absorbs hit below shield pool without touching HP"
    )
}

// 9. Crit EV over 50,000 seeded rolls matches analytic expected value within 0.5%
do {
    let eng = DamageEngine(model: .hyperbolic(k: 100.0))
    let hit = HitInput(
        rawDamage: 120.0,
        element: .physical,
        armorPen: ArmorPenetration(flat: 20.0, percent: 0.20),
        crit: CritSpec(chance: 0.30, multiplier: 2.25)
    )
    let templateDef = DefenderState(hp: 1_000_000.0, armor: 145.0) // effArmor = (145-20)*0.8 = 100 -> 0.5x
    let analyticEV = eng.expectedDamage(hit: hit, defender: templateDef)
    // Expected: 120 * 0.5 * (1 + 0.30 * 1.25) = 60 * 1.375 = 82.5

    var rng = SplitMix64(seed: 0xDA4A6E)
    var sumDmg = 0.0
    var crits = 0
    let trials = 50_000
    for _ in 0..<trials {
        var def = templateDef
        let out = eng.resolveHit(hit: hit, defender: &def, rng: &rng)
        sumDmg += out.mitigatedDamage
        if out.didCrit { crits += 1 }
    }
    let empiricalEV = sumDmg / Double(trials)
    let relErr = abs(empiricalEV - analyticEV) / analyticEV
    print(String(format: "crit_ev: analytic=%.4f empirical=%.4f relErr=%.4f%% crits=%d/%d", analyticEV, empiricalEV, relErr * 100.0, crits, trials))
    check(
        approx(analyticEV, 82.5) && relErr < 0.005,
        "50k seeded crit rolls match analytic EV=82.5 within 0.5% (empirical=\(empiricalEV), relErr=\(relErr))"
    )
}

// 10. Minimum-1 chip damage floor prevents 0-damage softlock on extreme armor
do {
    let eng = DamageEngine(model: .hyperbolic(k: 100.0))
    var def = DefenderState(hp: 50.0, armor: 50_000.0)
    var rng = SplitMix64(seed: 42)
    let outChip = eng.resolveHit(hit: HitInput(rawDamage: 5.0, minChipDamage: 1.0), defender: &def, rng: &rng)
    var defZero = DefenderState(hp: 50.0, armor: 50_000.0)
    let outNoChip = eng.resolveHit(hit: HitInput(rawDamage: 5.0, minChipDamage: 0.0), defender: &defZero, rng: &rng)
    check(
        approx(outChip.mitigatedDamage, 1.0) && approx(def.hp, 49.0) && outNoChip.mitigatedDamage < 0.02,
        "chip damage floor guarantees minimum 1 damage against extreme armor"
    )
}

// 11. Determinism: identical seeds produce identical combat outcomes
do {
    func simulateCombat() -> (Double, Double, Int) {
        let eng = DamageEngine(model: .hyperbolic(k: 100.0))
        var def = DefenderState(hp: 2000.0, shield: 150.0, armor: 180.0, resistances: ResistanceProfile(values: [.fire: 0.25]))
        var rng = SplitMix64(seed: 0xBEEF1234)
        var critCount = 0
        for i in 0..<25 {
            let hit = HitInput(
                rawDamage: 65.0 + Double(i % 5) * 10.0,
                element: i % 3 == 0 ? .fire : .physical,
                armorPen: ArmorPenetration(flat: 15.0, percent: 0.15),
                crit: CritSpec(chance: 0.25, multiplier: 2.0)
            )
            let out = eng.resolveHit(hit: hit, defender: &def, rng: &rng)
            if out.didCrit { critCount += 1 }
        }
        return (def.hp, def.shield, critCount)
    }
    let a = simulateCombat()
    let b = simulateCombat()
    check(approx(a.0, b.0) && approx(a.1, b.1) && a.2 == b.2, "seeded hit resolution is 100% deterministic")
}

// Benchmark for README
do {
    let eng = DamageEngine(model: .hyperbolic(k: 100.0))
    let hit = HitInput(
        rawDamage: 90.0,
        element: .physical,
        armorPen: ArmorPenetration(flat: 15.0, percent: 0.20),
        crit: CritSpec(chance: 0.25, multiplier: 2.0)
    )
    var rng = SplitMix64(seed: 0x123456)
    let start = DispatchTime.now().uptimeNanoseconds
    var sink = 0.0
    for _ in 0..<200_000 {
        var def = DefenderState(hp: 500.0, shield: 30.0, armor: 150.0)
        let out = eng.resolveHit(hit: hit, defender: &def, rng: &rng)
        sink += out.hpDamage
    }
    let elapsedUs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1000.0
    print(String(format: "bench: 200000 hit resolutions = %.1f us (%.2f ns/hit, sink=%.1f)", elapsedUs, (elapsedUs * 1000.0) / 200_000.0, sink))
}

if failed > 0 {
    print("\(passed) passed, \(failed) FAILED")
    exit(1)
}
print("\(passed)/\(passed) checks: all checks PASS")
