import Foundation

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

func makeCatalog() -> [StatusDefinition] {
    [
        StatusDefinition(
            id: "battle_shout",
            duration: 6.0,
            policy: .refreshDuration,
            tags: [.buff],
            modifiers: [
                StatModifier(stat: .attack, op: .flatAdd(20.0)),
                StatModifier(stat: .attack, op: .percentAdd(0.25))
            ]
        ),
        StatusDefinition(
            id: "frenzy",
            duration: 5.0,
            policy: .stackIntensity(maxStacks: 5, refreshDuration: true),
            tags: [.buff],
            modifiers: [
                StatModifier(stat: .attack, op: .percentAdd(0.10), scalesWithStacks: true),
                StatModifier(stat: .moveSpeed, op: .multiplicative(1.10), scalesWithStacks: true)
            ]
        ),
        StatusDefinition(
            id: "shield_wall",
            duration: 4.0,
            policy: .extendDuration(maxDuration: 10.0),
            tags: [.buff],
            modifiers: [
                StatModifier(stat: .defense, op: .flatAdd(40.0))
            ]
        ),
        StatusDefinition(
            id: "bleed",
            duration: 3.0,
            policy: .independentInstances(maxInstances: 3),
            tags: [.debuff, .bleed],
            tick: TickSpec(interval: 0.5, hpDeltaPerStack: -4.0),
            cleansePriority: 10
        ),
        StatusDefinition(
            id: "venom",
            duration: 4.0,
            policy: .stackIntensity(maxStacks: 4, refreshDuration: true),
            tags: [.debuff, .poison],
            tick: TickSpec(interval: 1.0, hpDeltaPerStack: -5.0),
            cleansePriority: 20
        ),
        StatusDefinition(
            id: "frost_chill",
            duration: 4.0,
            policy: .refreshDuration,
            tags: [.debuff, .slow, .magic],
            modifiers: [
                StatModifier(stat: .moveSpeed, op: .multiplicative(0.50)),
                StatModifier(stat: .attack, op: .multiplicative(0.80))
            ],
            cleansePriority: 30
        ),
        StatusDefinition(
            id: "boss_curse",
            duration: 8.0,
            policy: .refreshDuration,
            tags: [.debuff, .undispellable],
            modifiers: [
                StatModifier(stat: .defense, op: .percentAdd(-0.30))
            ],
            cleansePriority: 100
        ),
        StatusDefinition(
            id: "super_slow",
            duration: 3.0,
            policy: .refreshDuration,
            tags: [.debuff, .slow],
            modifiers: [
                StatModifier(stat: .moveSpeed, op: .multiplicative(0.05))
            ]
        ),
        StatusDefinition(
            id: "regen",
            duration: 3.0,
            policy: .refreshDuration,
            tags: [.buff],
            tick: TickSpec(interval: 0.5, hpDeltaPerStack: 6.0)
        )
    ]
}

func makeSystem(immunities: Set<EffectTag> = []) -> StatusSystem {
    StatusSystem(
        baseStats: [
            .attack: 100.0,
            .defense: 50.0,
            .moveSpeed: 1.0,
            .critChance: 0.15,
            .maxHP: 200.0
        ],
        hp: 200.0,
        immunities: immunities,
        definitions: makeCatalog()
    )
}

// 1. refreshDuration resets timer without stacking intensity
do {
    var sys = makeSystem()
    _ = sys.apply("battle_shout")
    sys.step(dt: 4.0)
    let remBefore = sys.active[0].remaining
    let r2 = sys.apply("battle_shout")
    let refreshedOK: Bool
    if case .refreshed = r2 { refreshedOK = true } else { refreshedOK = false }
    check(
        refreshedOK && approx(remBefore, 2.0) && approx(sys.active[0].remaining, 6.0) && sys.totalStacks(of: "battle_shout") == 1 && sys.activeCount(of: "battle_shout") == 1,
        "refreshDuration resets remaining duration without adding stacks"
    )
}

// 2. stackIntensity increments up to maxStacks and caps cleanly
do {
    var sys = makeSystem()
    for _ in 0..<8 {
        _ = sys.apply("frenzy")
    }
    check(
        sys.activeCount(of: "frenzy") == 1 && sys.totalStacks(of: "frenzy") == 5,
        "stackIntensity caps cleanly at maxStacks=5 after 8 applications"
    )
}

// 3. extendDuration adds duration and respects maxDuration cap
do {
    var sys = makeSystem()
    _ = sys.apply("shield_wall")
    _ = sys.apply("shield_wall")
    let after2 = sys.active[0].remaining
    _ = sys.apply("shield_wall")
    let after3 = sys.active[0].remaining
    check(
        approx(after2, 8.0) && approx(after3, 10.0),
        "extendDuration extends 4->8 and clamps at maxDuration=10"
    )
}

// 4. independentInstances track separate timers and expire individually
do {
    var sys = makeSystem()
    _ = sys.apply("bleed")
    sys.step(dt: 1.0)
    _ = sys.apply("bleed")
    sys.step(dt: 1.0)
    _ = sys.apply("bleed")
    let countAtT2 = sys.activeCount(of: "bleed")
    sys.step(dt: 1.1) // t = 3.1: first bleed expired, 2 remain
    let countAtT31 = sys.activeCount(of: "bleed")
    sys.step(dt: 1.0) // t = 4.1: second expired, 1 remains
    let countAtT41 = sys.activeCount(of: "bleed")
    sys.step(dt: 1.0) // t = 5.1: third expired, 0 remain
    check(
        countAtT2 == 3 && countAtT31 == 2 && countAtT41 == 1 && sys.activeCount(of: "bleed") == 0,
        "independentInstances maintain distinct timers and expire one by one"
    )
}

// 5. Ordered stat aggregation: (base + flat) * (1 + pctAdd) * mult
do {
    var sys = makeSystem()
    _ = sys.apply("battle_shout") // +20 flat, +25% add
    _ = sys.apply("frenzy")       // +10% add (1 stack)
    _ = sys.apply("frenzy")       // +10% add (2 stacks -> +20% add)
    _ = sys.apply("frost_chill")  // *0.80 multiplicative on attack
    // Expected attack: (100 + 20) * (1 + 0.25 + 0.20) * 0.80 = 120 * 1.45 * 0.80 = 139.2
    let atk = sys.computedStat(.attack)
    // Expected moveSpeed: 1.0 * (1.10^2) * 0.50 = 0.605
    let spd = sys.computedStat(.moveSpeed)
    check(
        approx(atk, 139.2) && approx(spd, 0.605),
        "ordered stat aggregation produces exact (base+flat)*(1+pctAdd)*mult math (atk=\(atk), spd=\(spd))"
    )
}

// 6. Stat clamp prevents inversion or sub-floor move speed
do {
    var sys = makeSystem()
    _ = sys.apply("super_slow") // 1.0 * 0.05 = 0.05, clamped to 0.20
    let spd = sys.computedStat(.moveSpeed)
    check(approx(spd, 0.20), "moveSpeed clamp enforces floor 0.20 (got \(spd))")
}

// 7. DoT ticks exact number of times across irregular dt steps without losing remainder
do {
    var sysUniform = makeSystem()
    var sysJitter = makeSystem()
    _ = sysUniform.apply("bleed") // 3.0s duration, 0.5s interval -> exact 6 ticks * -4 = -24 HP
    _ = sysJitter.apply("bleed")

    var uniformEvents: [TickEvent] = []
    for _ in 0..<60 {
        uniformEvents.append(contentsOf: sysUniform.step(dt: 0.05))
    }

    var rng = SplitMix64(seed: 0xC0FFEE)
    var jitterEvents: [TickEvent] = []
    var t = 0.0
    while t < 3.0 - 1e-9 {
        let stepDt = min(3.0 - t, 0.03 + rng.nextUnit() * 0.24)
        jitterEvents.append(contentsOf: sysJitter.step(dt: stepDt))
        t += stepDt
    }
    // Step a tiny extra bit to confirm no ghost ticks after expiry
    jitterEvents.append(contentsOf: sysJitter.step(dt: 0.25))

    check(
        uniformEvents.count == 6 && jitterEvents.count == 6 && approx(sysUniform.hp, 176.0) && approx(sysJitter.hp, 176.0),
        "DoT fires exact 6 ticks (-24 HP) across irregular dt steps (uniform=\(uniformEvents.count), jitter=\(jitterEvents.count), hp=\(sysJitter.hp))"
    )
}

// 8. HoT respects maxHP cap and does not overheal
do {
    var sys = makeSystem()
    sys.hp = 190.0
    _ = sys.apply("regen") // 6 ticks * +6 = +36, capped at maxHP=200
    let events = sys.step(dt: 3.0)
    check(events.count == 6 && approx(sys.hp, 200.0), "HoT heals cleanly up to maxHP without overhealing")
}

// 9. Immunity tag blocks application cleanly without adding state
do {
    var sys = makeSystem(immunities: [.poison, .slow])
    let r1 = sys.apply("venom")
    let r2 = sys.apply("frost_chill")
    let r3 = sys.apply("bleed")
    let appliedBleed: Bool
    if case .applied = r3 { appliedBleed = true } else { appliedBleed = false }
    check(
        r1 == .immune && r2 == .immune && appliedBleed && sys.active.count == 1,
        "immunity tags block matching debuffs while allowing unrelated effects"
    )
}

// 10. Cleanse removes highest-priority dispellable debuffs, preserves buffs and undispellable curses
do {
    var sys = makeSystem()
    _ = sys.apply("battle_shout") // buff
    _ = sys.apply("boss_curse")   // debuff, undispellable, prio 100
    _ = sys.apply("bleed")        // debuff, prio 10
    _ = sys.apply("venom")        // debuff, prio 20
    _ = sys.apply("frost_chill")  // debuff, prio 30

    let removed = sys.cleanse(targetTag: .debuff, maxRemove: 2)
    check(
        removed == ["frost_chill", "venom"] &&
        sys.activeCount(of: "battle_shout") == 1 &&
        sys.activeCount(of: "boss_curse") == 1 &&
        sys.activeCount(of: "bleed") == 1,
        "priority cleanse strips frost_chill then venom while keeping buff and undispellable curse (removed=\(removed))"
    )
}

// 11. Expired effects remove all modifiers cleanly returning to exact base stats
do {
    var sys = makeSystem()
    _ = sys.apply("battle_shout")
    _ = sys.apply("frenzy")
    _ = sys.apply("frost_chill")
    sys.step(dt: 10.0)
    check(
        sys.active.isEmpty &&
        approx(sys.computedStat(.attack), 100.0) &&
        approx(sys.computedStat(.defense), 50.0) &&
        approx(sys.computedStat(.moveSpeed), 1.0),
        "all modifiers vanish cleanly on expiration, returning to base stats"
    )
}

// 12. Determinism: identical seeded workload produces identical state hashes
do {
    func runWorkload() -> (UInt64, Double, Int) {
        var sys = makeSystem()
        var rng = SplitMix64(seed: 0x51A705)
        let ids = ["battle_shout", "frenzy", "shield_wall", "bleed", "venom", "frost_chill", "regen"]
        var tickCount = 0
        for stepIdx in 0..<240 {
            if stepIdx % 11 == 0 {
                let pick = ids[Int(rng.nextUInt64() % UInt64(ids.count))]
                _ = sys.apply(pick)
            }
            if stepIdx % 47 == 0 {
                _ = sys.cleanse(targetTag: .debuff, maxRemove: 1)
            }
            let dt = 0.02 + rng.nextUnit() * 0.08
            tickCount += sys.step(dt: dt).count
        }
        return (sys.stateHash(), sys.hp, tickCount)
    }

    let a = runWorkload()
    let b = runWorkload()
    check(a.0 == b.0 && approx(a.1, b.1) && a.2 == b.2, "seeded simulation is 100% bit-deterministic (hash=\(String(a.0, radix: 16)), ticks=\(a.2))")
}

// Benchmark (for README measured performance)
do {
    var entities = (0..<200).map { _ in makeSystem() }
    for i in entities.indices {
        _ = entities[i].apply("battle_shout")
        _ = entities[i].apply("frenzy")
        _ = entities[i].apply("frenzy")
        _ = entities[i].apply("bleed")
        _ = entities[i].apply("venom")
        _ = entities[i].apply("frost_chill")
    }
    let start = DispatchTime.now().uptimeNanoseconds
    var acc = 0.0
    for _ in 0..<60 {
        for i in entities.indices {
            _ = entities[i].step(dt: 1.0 / 60.0)
            acc += entities[i].computedStat(.attack)
        }
    }
    let elapsedUs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1000.0
    let perFrameUs = elapsedUs / 60.0
    print(String(format: "bench: 200 entities x 6 statuses x 60 frames = %.1f us total (%.2f us/frame, sink=%.1f)", elapsedUs, perFrameUs, acc))
}

if failed > 0 {
    print("\(passed) passed, \(failed) FAILED")
    exit(1)
}
print("\(passed)/\(passed) checks: all checks PASS")
