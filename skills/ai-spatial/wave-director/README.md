# Wave director

## What it is
A wave director builds each enemy wave from a budget of points: every enemy type has a cost, each wave gets a budget that follows a pacing curve (steady growth, boss waves, breathers), and the director spends the budget on random affordable enemies. The result is waves that scale predictably, never exceed a difficulty you chose, and still vary from run to run.

![budget per wave and composition](media/waves.png)

White line: budget per wave. Stacked bars: what it was spent on. Wave 5, 10, 15 and so on are boss waves (higher budget, one boss bought first); the wave after each is a breather. New types unlock at their `minWave`.

## When to use / when not
Use it for tower defense, wave survival, horde modes, roguelike room spawns, anything where "how hard is wave N" must be a number you control.

Do not use it for hand-authored encounters (scripted bosses with phases) or for dynamic difficulty from player performance alone. You can combine them: the director sets the budget and an adaptive system scales it by 0.8 to 1.2.

## How it works
- Budget: `base * growth^(wave - 1)`. Boss wave (every 5th): x1.4. Wave after a boss wave: x0.6 (breather). Starting guesses: base 20, growth 1.18, 5 waves per cycle.
- Compose: if it is a boss wave, buy the strongest unlocked boss first. Then repeat: list the non-boss types that are unlocked and affordable (`cost * groupSize <= remaining`), pick one with probability proportional to `weight`, spend, repeat until nothing is affordable.
- Swarm types spawn as a group (`groupSize`, rats come in 3) and cost the whole group.
- Schedule: spawn times are drawn in sorted order over the wave duration, then warped with `u - burstiness * sin(4 pi u) / (4 pi)` which bunches spawns into clumps with lulls between (`burstiness` 0.6, starting guess; 0 is even).
- Guarantee: spent <= budget, and the leftover is less than the cheapest affordable enemy, so the budget is used almost fully.

Growth numbers: with 1.18 per wave the budget doubles about every 4.2 waves (ln 2 / ln 1.18). Wave 10 is 4.4x wave 1 and wave 30 is 144x wave 1 (the chart shows this: early waves are tiny next to wave 30). Pick growth so the budget matches the growth of player power, not for the sake of a pretty chart. Linear growth (`base + slope * wave`) is gentler and often better for 20 wave games.

Tuning (all starting guesses):

| Parameter | Start | Notes |
|---|---|---|
| base budget | 20 | about 7 grunts in wave 1 |
| growth | 1.18 | 1.10 for long games, 1.25 for short ones |
| boss multiplier / breather | 1.4 / 0.6 | the contrast matters more than the exact numbers |
| enemy costs | proportional to threat (hp x dps / 10) | calibrate by playtest; a brute is 12 grunts of danger only if it is |
| unlock waves | 1, 3, 5, 8 | one new type per few waves keeps it fresh |
| burstiness | 0.6 | spawns per second vary strongly with high values |

## Code walk-through
Files: `WaveDirector.swift`, `main.swift` (tests, `--dump`).

Budget with pacing:
```swift
var b = baseBudget * pow(growth, Double(w - 1))
if isBossWave(w) { b *= bossMultiplier }
if isBreather(w) { b *= breatherMultiplier }
```
Weighted pick among affordable options:
```swift
let options = pool.filter { $0.cost * $0.groupSize <= left }
var r = Float.random(in: 0..<total, using: &rng)
for o in options { r -= o.weight; if r < 0 { pick = o; break } }
```
Everything takes an injected RNG, so waves are replayable from a seed (useful for daily challenges and bug reports).

## Pitfalls
- Costs that do not reflect real threat: a "cheap" fast archer can be deadlier than its cost. Playtest and adjust costs, not the algorithm.
- Spending only on the most expensive type (greedy): waves become boring. Use weighted random.
- Unlocking powerful types too early: wave 2 with a boss destroys new players.
- Leftover budget silently thrown away every wave: here the leftover is smaller than the cheapest enemy. Check with the invariant test.
- Using the global random generator: waves cannot be reproduced.
- Spawning everything at once on the first frame: use the schedule so the player can react.
- Exponential growth forever: late waves become impossible or take too long. Cap the budget or switch to linear growth after wave N.
- Forgetting the breather: constant pressure feels like a treadmill. Relief waves make the next boss wave feel big.

## How we test it
10 groups, prints `all checks PASS`:
- over 1,400 generated waves (200 seeds, 7 wave numbers) spent <= budget and the leftover is smaller than the cheapest enemy;
- same seed repeats, another seed differs; `minWave` is never violated; wave 1 contains only rats and grunts;
- boss waves contain a boss (the strongest unlocked), ordinary waves do not;
- pacing: wave 6 budget well below wave 5, wave 7 above wave 6, the trend rises every 5 waves, the geometric formula holds;
- schedule: one event per enemy, sorted, inside the duration, same total cost; burstiness raises the spread of spawns per second by more than 1.5x;
- all unlocked types show up over 400 waves; a tiny budget spawns nothing; swarm groups come in threes.

Run:
```
swiftc -O WaveDirector.swift main.swift -o /tmp/waves && /tmp/waves
python3 render.py      # writes media/waves.png
```

## Try this
1. Switch to linear growth `base + 6 * wave` and compare the chart.
2. Add an adaptive multiplier (0.8 to 1.2) from the player's health at the end of the previous wave.
3. Add an "elite" modifier that doubles an enemy's cost and adds a status effect, and see how compositions change.
