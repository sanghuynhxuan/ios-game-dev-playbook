# progression-curves

## What it is

XP and stat curves you can design from a **time target** instead of guessing constants: linear, polynomial and exponential level costs, a closed form that fits a polynomial to "level 1 takes 2 minutes, level 30 takes 40 minutes", cumulative time to reach a level, and the stat scaling rule that keeps fights the same length as the player grows.

![curves](media/progression-curves.png)

## When to use / when not

Use for RPG levels, mastery ranks, battle pass tiers, upgrade costs, enemy stat scaling, idle game generators.

Not needed for games with no persistent numbers (arcade, puzzle). Not a substitute for playtests: the curve gives pacing on paper, the earn rate model is where reality differs.

## How it works

Level cost `c(l)` is the XP to go from level l to l+1. Three shapes:

| Shape | Formula | Feel |
|---|---|---|
| Linear | `a * l` | Flat. Level 30 costs 30x level 1. Fine for short games |
| Polynomial | `k * l^p` (p 1.5 to 2.5 common) | Smooth long game, the default recommendation |
| Exponential | `k * g^(l-1)` (g 1.05 to 1.2) | Idle games. Compounds without limit: levels 30 to 60 cost x30 at g 1.12 |

Time per level is what the player feels: `minutes(l) = c(l) / earnRate(l)`, and the earn rate rises with level (`1 + 0.08 (l-1)` here, a starting guess) because content gets richer.

Fitting from targets, closed form. With earn base 1 and `minutes(l) = k l^p / (1 + g (l-1))`:

```
k = m1                                   (level 1 takes m1 minutes)
p = ln( mN * (1 + g (N-1)) / m1 ) / ln N (level N takes mN minutes)
```

For m1 = 2, mN = 40, N = 30, g = 0.08: p = 1.234 and total time to level 30 is 11.9 hours (measured by the test, assumes the earn model).

Stat scaling: `stat(l) = base * m^(l-1)`. If enemy hp grows 12 percent per level and player damage 10 percent, time to kill drifts by 1.12/1.10 per level: x1.69 longer at level 30. Keep the multipliers equal, or add a deliberate small drift (1 percent) as a design choice.

| Parameter | Starting guess | Tune by |
|---|---|---|
| m1 (first level, minutes) | 1 to 3 | Hook: first level up inside the first session minutes |
| mN (last level, minutes) | 20 to 60 | Session length at end game |
| earn growth g | 0.05 to 0.1 | Compare with real telemetry |
| per level stat multiplier | 1.08 to 1.15 | Keep ttk flat |

## Code walk-through

```swift
func fitPoly(m1: Double, mN: Double, n: Int, growth g: Double) -> Curve {
    let p = log(mN * (1 + g * Double(n - 1)) / m1) / log(Double(n))
    return .poly(k: m1, p: p)
}
func minutes(_ c: Curve, level l: Int, base: Double, growth g: Double) -> Double {
    c.cost(l) / earnRate(level: l, base: base, growth: g)
}
func level(forXP xp: Double, maxLevel: Int = 200) -> Int {   // binary search
    var lo = 1, hi = maxLevel
    while lo < hi { let mid = (lo + hi + 1) / 2
        if total(toReach: mid) <= xp { lo = mid } else { hi = mid - 1 } }
    return lo
}
```

`level(forXP:)` is monotone, so a binary search over the cumulative cost is exact and needs no float inverse.

## Pitfalls

1. **Designing XP, not time.** Raw XP numbers say nothing about pacing. Always convert to minutes with an earn model.
2. **Level 1 to 2 too slow or too fast.** Under 30 seconds feels free, over 5 minutes feels like a wall. Fit m1 explicitly.
3. **Exponential beyond the design range.** Cost at level 60 is 30x level 30 at g 1.12. Cap levels or switch to polynomial after a threshold.
4. **Mismatched stat growth.** Enemy hp and player damage scale at different rates and fights double in length. Test ttk at levels 1, 10, 30.
5. **Integer rounding at low levels.** `Int(base * 1.1)` stalls at small bases (10 to 11 to 12 then jumps). Round at display time, store doubles.
6. **Changing the curve after launch.** Players lose levels or gain many. Keep total XP as the saved truth and derive level from the curve.

## How we test it

11 checks: the fit hits level 1 and level 30 times exactly, cost increases every level, `level(forXP:)` inverts `total(toReach:)` including the exact boundary, total time is in a 3 to 15 hour band, no level from 4 on is more than 1.25x slower than the one before, exponential vs polynomial growth past level 30, linear flatness, drift of 1.69x from 12 vs 10 percent scaling, and zero drift when matched.

```
swiftc -O Curves.swift main.swift -o /tmp/curves && /tmp/curves
/tmp/curves dump /tmp/cdata && python3 render.py /tmp/cdata media/progression-curves.png
```

## Try this

1. Set targets of 1 minute for level 1 and 90 minutes for level 50. Print p and total hours. Is that the game you want?
2. Add a "soft cap" after level 30 where cost is `c(30) * 1.5^(l-30)`. Compare time per level to pure polynomial.
3. Make enemy hp scale 1.10 and player damage come from gear drops that arrive every 3 levels as a x1.35 jump. Plot ttk and find the worst level.
