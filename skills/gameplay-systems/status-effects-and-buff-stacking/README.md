# status-effects-and-buff-stacking

## What it is

A deterministic RPG and action-game status effect and buff engine in pure Swift. It handles four stacking policies (`.refreshDuration`, `.stackIntensity`, `.extendDuration`, `.independentInstances`), ordered stat aggregation (`base -> flat additive -> percent additive -> multiplicative -> clamp`), fixed-interval DoT and HoT ticking immune to variable `dt` jitter, immunity tags, and priority-ordered debuff cleansing.

## When to use / when not

Use it in any action RPG, roguelike, strategy game, or auto-battler where buffs, debuffs, slows, poisons, and cleanses interact on the same entity. Separating status rules from combat presentation lets you run headless balance sims and deterministic replays on the exact same code.

Do not use it if your game only has one boolean power-up timer (a single `Float` countdown is simpler). If you have thousands of units with complex cross-entity aura graphs, add a dirty-flag cache around `computedStat` and a spatial aura manager on top.

## How it works

Each active status is stored as an `ActiveStatus` with a monotonic `instanceID`, remaining duration, stack count, and a `tickAccumulator`.

1. **Stacking policies** on re-application of `defID`:
   - `.refreshDuration`: resets `remaining = max(remaining, duration)` without adding stacks.
   - `.stackIntensity(maxStacks, refreshDuration)`: increments `stacks` up to `maxStacks`, optionally refreshing duration.
   - `.extendDuration(maxDuration)`: adds `duration` to `remaining`, clamped to `maxDuration`.
   - `.independentInstances(maxInstances)`: appends a new instance with its own timer; if at cap, evicts the instance closest to expiring (tie-breaking by oldest `instanceID`).
2. **Ordered stat aggregation** evaluates every active modifier for a stat in a fixed four-stage pipeline:
   ```
   raw = (base + sum(flatAdd)) * max(0, 1 + sum(percentAdd)) * product(multiplicative)
   final = clamp(raw, bounds.min, bounds.max)
   ```
   Summing percentage modifiers before multiplying prevents runaway exponential scaling from stacked additive buffs, while multiplicative modifiers (such as a 0.50x frost slow or 1.10x per-stack frenzy haste) compose cleanly without inverting stats below zero.
3. **Jitter-free DoT/HoT ticks** clamp `effectiveDt = min(dt, remaining)` before adding to `tickAccumulator`, then fire a `while` loop draining `interval` with a `1e-9` boundary tolerance. A 3.0 s bleed with a 0.5 s interval fires exact 6 ticks (`-24 HP`) whether stepped at uniform `0.05 s` frames or randomized `dt` in `[0.03, 0.27] s`.
4. **Priority cleanse** filters active statuses matching `targetTag` while excluding `.undispellable` (and excluding `.buff` when cleansing `.debuff`), sorts by `(cleansePriority desc, remaining desc, instanceID asc)`, and strips up to `maxRemove`.

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| `moveSpeed` clamp bounds | `[0.20, 3.00]` | GUESS | Prevents freeze-lock or tunnel-speed exploits |
| `frenzy` cap / haste per stack | `5 stacks`, `1.10x` | GUESS | Starting action-RPG ramp; tune by TTK telemetry |
| `bleed` tick interval / duration | `0.5 s` / `3.0 s` | GUESS | 6 crisp ticks over 3 seconds |
| Stacked attack (`+20 flat`, `+25%`, `+20%`, `*0.80`) | `139.20` (from `100.0`) | MEASURED | Exact `(100 + 20) * 1.45 * 0.80` |
| Jittered bleed ticks (`dt in [0.03, 0.27] s`) | `6 ticks`, `HP 200 -> 176` | MEASURED | Identical to uniform `0.05 s` stepping |
| 200 entities x 6 statuses x 60 frames (Apple Silicon laptop class) | `208.13 us/frame` (`12.49 ms` total) | MEASURED | ~1.04 us per entity per frame, `-O` build |

## Code walk-through

```swift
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
```

Recomputing stats purely from `baseStats` plus the current `active` list makes modifier removal trivial: when an effect expires or is cleansed, deleting its entry automatically restores exact base values with zero floating-point drift.

## Pitfalls

1. **Mutating cached stats on apply and undoing on expire.** Adding `+20%` on apply and dividing by `1.20` on expire accumulates rounding drift and breaks completely when two percentage buffs overlap. Always recompute from base stats (caching behind a dirty bit if needed).
2. **Dropping remainder time on DoT ticks.** Writing `if accumulator >= interval { accumulator = 0 }` loses excess frame time on every tick; at 30 fps a 0.5 s DoT silently loses ticks. Always subtract `interval` inside a `while` loop and clamp `effectiveDt` to `remaining`.
3. **Allowing additive debuffs to invert a stat.** Two `-60%` armor shreds summed to `-120%` turn positive defense negative unless you floor `(1 + percentAddSum)` at `0.0` and apply per-stat `StatBounds`.
4. **Cleansing buffs or boss curses by accident.** Checking only "is this a modifier?" strips positive buffs or raid mechanics. Tag every definition explicitly (`.buff`, `.debuff`, `.undispellable`) and verify the cleanse filter in tests.
5. **Non-deterministic tie-breaking on eviction or cleanse.** Sorting only by `remaining` produces arbitrary removal order when two debuffs are applied on the same tick. Break ties with monotonic `instanceID`.

## How we test it

Compile and run with:

```sh
swiftc -O -swift-version 5 StatusEffects.swift main.swift -o /tmp/t_status && /tmp/t_status && rm -f /tmp/t_status
```

The 12 checks in `main.swift` verify: `.refreshDuration` timer reset without extra stacks, `.stackIntensity` cap enforcement, `.extendDuration` cap enforcement, `.independentInstances` individual expiration, exact `(base + flat) * (1 + pctAdd) * mult` stat math, lower-bound stat clamping, exact DoT tick counts under randomized `dt` jitter, HoT `maxHP` clamping, immunity tag blocking, priority debuff cleansing that preserves buffs and `.undispellable` curses, full reversion to base stats on expiration, and bit-identical seeded determinism.

## Try this

1. Add a `.stackIntensity` bleed variant with `refreshDuration: false` so old stacks can expire while new stacks are applied, and write a check verifying its remaining timer never increases on re-application.
2. Add a dirty flag (`statsDirty: Bool`) and a `[StatKind: Double]` cache to `StatusSystem`, invalidate it on `apply`, `cleanse`, and expiration, and re-run the 200-entity benchmark to measure the speedup.
3. Add a `shield` or `stun` query helper (`isStunned: Bool`) backed by `.stun` tags and add an immunity test where a boss gains `.stun` immunity below 50% HP.
