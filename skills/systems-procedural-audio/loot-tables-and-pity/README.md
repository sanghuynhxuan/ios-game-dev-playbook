# loot-tables-and-pity

## What it is

Weighted loot tables with rarity tiers, plus two bad-luck protections: a **soft and hard pity** timer for the top rarity and a **minimum rarity guarantee** every N pulls. Includes the exact math for expected pulls per legendary, and a 100k pull simulation that asserts the rates.

![distribution](media/loot-distribution.png)

Left: without pity some players wait over 1000 pulls. Middle: with pity nobody waits over 90. Right: the rate curve (flat at 0.6 percent, then rising steeply from pull 74, 100 percent at 90).

## When to use / when not

Use for chests, gacha pulls, card packs, drop tables, crafting results. Anything random where a player can feel cheated by a streak.

Do not hide pity in a paid loot box without checking local rules: several regions require published odds, and some require disclosing pity. Publish the real numbers. For a purely skill based game, skip it.

## How it works

A weighted pick draws `roll = unit() * totalWeight` and subtracts weights until it goes negative. Weights do not need to sum to 100.

Rarity table used here (weights, starting guesses):

| Rarity | Weight | Share of non-legendary pulls |
|---|---|---|
| Common | 600 | 60.0% |
| Uncommon | 280 | 28.0% |
| Rare | 100 | 10.0% |
| Epic | 20 | 2.0% |
| Legendary | separate roll | base 0.6% |

Legendary is rolled first, with its own rate that depends on how many pulls since the last one (`k` is the pull number, counting from 1):

```
rate(k) = 1                              if k >= 90        (hard pity)
        = base + 0.06 * (k - 74 + 1)     if k >= 74        (soft pity)
        = 0.006                          otherwise
```

Expected pulls per legendary is exact: `E = sum over k of P(no legendary before pull k)`, computed in `expectedPullsPerLegendary`. With these numbers it is 62.3 pulls (1.6 percent effective rate) versus 166 pulls without pity.

Rare guarantee: if the last 9 pulls were all below rare, the 10th is re-rolled from the rare-and-better sub table. This caps droughts at 9 (measured), versus 80 in the same 100k pulls without it.

| Knob | Start | Effect |
|---|---|---|
| `base` | 0.006 | The advertised rate |
| `softStart` | 74 | Where the curve bends. Lower means generous |
| `softStep` | 0.06 | Steepness. 0.06 reaches 100 percent about 17 pulls later |
| `hardCap` | 90 | Worst case |
| `rareEvery` | 10 | Mid tier drought limit |

All of these are starting guesses. Tune against your price and session length: a player should typically see a top item within one or two sessions.

## Code walk-through

```swift
mutating func pull(_ rng: inout PCG32) -> Rarity {
    let k = sinceLegendary + 1
    let rate = usePity ? cfg.legendaryRate(pullNumber: k) : cfg.base
    if rng.unit() < rate { sinceLegendary = 0; sinceRarePlus = 0; return .legendary }
    sinceLegendary += 1
    var r = lower.pick(&rng)
    if usePity && r < .rare && sinceRarePlus + 1 >= cfg.rareEvery { r = rarePlus.pick(&rng) }
    sinceRarePlus = r >= .rare ? 0 : sinceRarePlus + 1
    return r
}
```

Pity counters (`sinceLegendary`, `sinceRarePlus`) belong in the **save file**. If they reset on relaunch, players lose protection and notice.

## Pitfalls

1. **Not persisting the pity counter.** Quitting the app must not reset it. Put it in the save (see `save-system`).
2. **Modulo bias or float edge.** The loop falls through to the last entry on rounding; do not return nil.
3. **Pity applies to the wrong roll.** Rolling pity after the table makes odds inconsistent. Roll the protected tier first, then the rest.
4. **Rate drift from the guarantee.** The rare re-roll raises rare and epic shares above the published table. Publish the effective numbers, measured by simulation.
5. **Shared counter across banners.** Decide on purpose whether pity carries over. Players expect it per banner, state it in the UI.
6. **Testing with one seed.** One 100k run can pass by luck. Use tolerances from the binomial standard deviation (for 0.4 percent over 100k, sigma is about 0.02 points) and try several seeds.

## How we test it

`main.swift` runs 10 checks: table rates within tolerance, the max gap without pity above 400, with pity never above 90, rare drought capped at 9 vs 80, simulated mean matches the exact formula within 3 percent, effective rate range, monotone curve ending at 1.0, and same seed same drops. `dump <dir>` writes CSVs for `render.py`.

```
swiftc -O Loot.swift main.swift -o /tmp/loot && /tmp/loot            # tests
/tmp/loot dump /tmp/lootdata && python3 render.py /tmp/lootdata media/loot-distribution.png
```

## Try this

1. Make a "50/50" banner: after a legendary, 50 percent it is the featured item, and a loss guarantees the next one. Add a counter and assert the long run featured share is 75 percent.
2. Halve `softStep` and find the new mean pulls per legendary with the exact formula. Then check by simulation.
3. Add duplicate protection: drop items you do not own first with weight x3. Assert that after 50 pulls a player owns more distinct items than without it.
