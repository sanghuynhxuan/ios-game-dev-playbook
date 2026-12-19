# damage-formula-and-mitigation

![Hyperbolic armor vs linear %DR](media/damage-ehp.png)

## What it is

An RPG damage resolution and effective-HP (EHP) math core in pure Swift. It compares hyperbolic armor (`mitigation = armor / (armor + K)`) against naive linear percentage reduction, implements ordered armor penetration (flat then percentage), clamped elemental resistance and weakness, exact analytic critical-hit expected value (EV) alongside seeded rolls, absorb-shield overflow to HP, and a configurable minimum chip-damage floor.

## When to use / when not

Use it in action RPGs, MOBAs, tactical strategy games, and roguelikes whenever armor, penetration, elemental affinities, shields, and critical strikes combine on every hit. Hyperbolic armor eliminates the balance cliff of linear percentage reduction while keeping itemization math transparent for both designers and players.

Do not use it if your game uses simple flat subtraction (`max(1, atk - def)`) intentionally for low-number retro tactics (such as Fire Emblem style 10-30 HP pools), where hyperbolic fractions feel overly subtle.

## How it works

1. **Hyperbolic armor vs linear %DR**:
   - Hyperbolic damage multiplier for `armor >= 0`: `M(armor) = K / (armor + K)`, so `mitigation = armor / (armor + K)`.
   - Effective HP is `EHP = baseHP / M(armor) = baseHP * (1 + armor / K)`. Every `+K` armor adds exact `+100%` of `baseHP` linearly, with no asymptote toward invulnerability.
   - Naive linear reduction `M(armor) = 1 - min(cap, armor * p)` creates a convex EHP cliff: going from 80% DR to 90% DR doubles EHP, and going from 90% to 95% doubles it again.
2. **Ordered armor penetration**:
   - Apply flat penetration first, then percentage penetration on remaining positive armor, then clamp at `minEffectiveArmor` (default `0.0`):
     `afterFlat = armor - flat; eff = max(minEffectiveArmor, afterFlat > 0 ? afterFlat * (1 - pct) : afterFlat)`.
   - Documenting this order prevents silent stat-budget drift (flat-first favors tanks slightly less against mixed builds than percent-first; pick one order and lock it in tests).
3. **Elemental resistance and weakness**:
   - `elementMultiplier = 1.0 - clamp(resistance, minResistance, maxResistance)`. Default bounds `[-1.0, 0.75]` cap weaknesses at `2.0x` damage and resistances at `75%` reduction.
4. **Crit EV and seeded rolls**:
   - Analytic multiplier is `1 + chance * (multiplier - 1)`. `expectedDamage` accounts for `minChipDamage` on both crit and non-crit branches so designers can check DPS math without Monte Carlo noise.
5. **Shield overflow and chip floor**:
   - After armor, element, and crit scaling, positive raw hits floor at `minChipDamage` (default `1.0`). Shields absorb up to `min(defender.shield, mitigated)` and overflow the exact remainder into `defender.hp`.

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| Hyperbolic armor constant `K` | `100.0` (chart also plots `50`, `200`) | GUESS | Set `K` near mid-game average armor so 50% DR feels earned |
| Elemental resistance clamp | `[-1.0, +0.75]` (`2.0x` weak to `75%` res) | GUESS | Prevents accidental 100% immunity from stacking gear |
| Minimum chip damage floor | `1.0` | GUESS | Prevents 0-damage softlocks against heavily armored bosses |
| Hyperbolic `K=100` EHP at `0 / 100 / 200 / 300` armor (`1000 HP`) | `1000 / 2000 / 3000 / 4000` | MEASURED | Strictly `+1000 EHP` per `+100 armor` |
| Linear `0.45%/pt` (cap `95%`) EHP at `200` vs `220` armor (`1000 HP`) | `10,000` (`10x`) vs `20,000` (`20x`) | MEASURED | `+20 armor` adds `+10,000 EHP` cliff |
| Crit EV (`120 raw`, `145 armor`, `20 flat + 20% pen`, `30% x 2.25`) | Analytic `82.5000`, 50k seeded `82.3290` (`0.21%` err) | MEASURED | `14,886 / 50,000` crits via `SplitMix64` |
| 200,000 full hit resolutions (Apple Silicon laptop class) | `4633.4 us` (`23.17 ns/hit`) | MEASURED | `-O` build, includes RNG crit roll and shield overflow |

## Code walk-through

```swift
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
            return 2.0 - safeK / (safeK - armor)
        }
    case .linearPercent(let perPoint, let maxReduction):
        let cap = min(0.999999, max(0.0, maxReduction))
        let dr = min(cap, max(-1.0, armor * perPoint))
        return 1.0 - dr
    }
}
```

Keeping `effectiveArmor` and `damageMultiplier` pure functions lets both `expectedDamage` (UI tooltips and balance scripts) and `resolveHit` (live combat) share the exact same mitigation math with zero divergence.

## Pitfalls

1. **Stacking linear percentage DR without realizing EHP is hyperbolic.** Adding `+10% DR` to a character at `80% DR` does not make them 10% tankier; it halves incoming damage from `20%` to `10%`, doubling their EHP. Use `armor / (armor + K)` whenever armor can be stacked freely.
2. **Unspecified flat vs percent armor penetration order.** Swapping the order changes `200 armor` against `40 flat + 25% pen` from `120` to `110`. Document one order and assert it in unit tests.
3. **Dropping shield overflow damage.** Writing `if shield > 0 { shield = max(0, shield - dmg) }` lets a 1 HP barrier completely swallow a 500 damage boss slam. Always carry `mitigated - absorbed` directly into `hp`.
4. **Allowing armor to drive damage to zero.** Rounding `0.3` mitigated damage to `0` softlocks encounters where low-level minions or fast multi-hit weapons chip a high-armor target. Apply an explicit `minChipDamage` floor on positive raw hits.
5. **Testing RNG combat only with single samples.** A bug in crit chance or multiplier math easily hides in one hit. Always assert Monte Carlo convergence over tens of thousands of seeded rolls against the analytic EV.

## How we test it

Compile and run the 11 checks with:

```sh
swiftc -O -swift-version 5 DamageFormula.swift main.swift -o /tmp/t_dmg && /tmp/t_dmg && rm -f /tmp/t_dmg
```

Regenerate `media/damage-ehp.png` directly from Swift `--dump` data with:

```sh
/opt/homebrew/bin/python3 -B render.py
```

The 11 checks in `main.swift` verify: zero armor yielding 100% damage, `armor == K` yielding exact 50% DR and 2x EHP, strictly linear hyperbolic EHP increments, nonlinear linear-%DR explosion near cap, flat-then-percent penetration order with floor clamp, elemental resistance/weakness scaling and caps, partial shield absorption with exact HP overflow, full shield absorption leaving HP intact, 50,000-roll crit EV matching analytic EV within 0.5%, minimum-1 chip damage floor, and seeded determinism.

## Try this

1. Swap `effectiveArmor` to apply percentage penetration before flat penetration, re-run check 5, and measure how much stronger flat penetration becomes against high-armor bosses (`armor = 400`).
2. Set `minEffectiveArmor = -100.0` on `DamageEngine` and write a test verifying that heavy armor shred amplifies physical damage smoothly up to `1.5x` at `-K` armor.
3. Add a `damageType == .trueDamage` path that bypasses both armor and elemental resistances (while still hitting shields first) and compare its EHP curve against `K = 100` in `render.py`.
