# balance-simulation-and-monte-carlo

![Monte Carlo Balance Simulation and Regression Gate](media/monte-carlo.png)

## What it is

A dependency-free Swift headless Monte Carlo game-balance simulator and regression-gate engine. It executes `N` deterministically seeded trials of any combat, economy, or progression simulation closure `(inout SplitMix64) -> TrialOutcome`, computes exact distribution summary statistics (mean, sample standard deviation, min/max, and linearly interpolated `p10`/`p50`/`p90`/`p99` percentiles), bounds win-rate with the Wilson score 95% confidence interval (which stays strictly inside `[0, 1]` even at `0/n` or `n/n`), estimates required trial counts `N` for a target margin of error, runs 1D parameter sensitivity sweeps, and compares candidate builds against a stored baseline snapshot to emit structured PASS/FAIL balance regression alerts.

## When to use / when not

Use this whenever you ship tuning changes (boss HP, weapon DPS, loot drop rates, card mana curves, stamina cooldowns) and need fast, repeatable statistical evidence before merging to main. Running 10,000 headless combat simulations in ~11 ms lets CI catch accidental +35% enemy damage regressions or stealth TTK shifts before a single QA tester boots the build.

Do not treat headless Monte Carlo as a full replacement for live human playtesting: bots do not capture input ergonomics, camera readability, or creative exploits that players discover. Also do not use binomial win-rate Wilson intervals alone for heavy-tailed continuous economy metrics (like soft-currency inflation across 30 days), where percentile tracking (`p50`/`p90`/`p99`) or bootstrap intervals are more informative.

## How it works

Each trial receives an independent, reproducible `SplitMix64` state derived from `(seed, trialIndex)` via `SplitMix64.mix(seed ^ (UInt64(i + 1) &* 0x9e3779b97f4a7c15))`, and steps the simulation with an explicit fixed timestep (`dt = 0.25 s`).

Three statistical primitives drive the analysis:

1. **Wilson score 95% confidence interval**: Given `k` wins in `n` trials with `pHat = k / n` and `z = 1.959964` (`z^2 = 3.841459`), let `denom = 1 + z^2 / n`. The center is `(pHat + z^2 / (2n)) / denom` and the half-width is `(z / denom) * sqrt(pHat * (1 - pHat) / n + z^2 / (4n^2))`. Unlike the naive Wald interval `pHat +/- z * sqrt(pHat * (1 - pHat) / n)`, Wilson never collapses to zero width at `0/50` or `50/50` and never overshoots `[0, 1]` near extremes.
2. **Sample-size estimator**: For a desired half-width margin of error `E` at expected win-rate `p`, `N = ceil(z^2 * p * (1 - p) / E^2)`. Halving the margin of error from `+/-4%` to `+/-2%` scales required trials by ~4x (`601 -> 2,401` at `p = 0.50`).
3. **Regression gate**: A candidate build is compared against a baseline snapshot across win-rate and duration percentiles (`p50`, `p90`). A win-rate regression alert fires only when both the absolute shift exceeds `maxWinRateDelta` AND the two Wilson 95% intervals are disjoint (`!candidate.winRate.overlaps(baseline.winRate)`), eliminating false alarms caused by ordinary sampling noise.

Starting tuning parameters and measured outputs from the test harness (Apple Silicon laptop class):

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| Target win-rate balance band | `45%` to `55%` | GUESS | Starting design envelope for a challenging skill-based boss encounter |
| Simulation fixed timestep (`dt`) | `0.25 s` | GUESS | Coarse enough for >800k runs/s while resolving discrete swings and heals |
| Regression tolerances | Win-rate `> 3 pp` (disjoint CI), `p50 > 10%`, `p90 > 15%` | GUESS | Balances sensitivity against sampling variance at `N = 2,500` |
| Sample size for `+/-4%` vs `+/-2%` MoE (`p = 0.5`) | `601` -> `2,401` trials (ratio `3.995x`) | MEASURED | Matches analytic `1 / E^2` quadratic scaling (`p = 0.1` needs `865` at `+/-2%`) |
| Wilson 95% CI on `50 / 100` | `[0.4038, 0.5962]` | MEASURED | Matches analytic bounds `[0.404, 0.596]` within `1e-3` |
| Wilson 95% CI on `0 / 50` and `50 / 50` | `[0.0000, 0.0713]` and `[0.9287, 1.0000]` | MEASURED | Stays inside `[0, 1]`; naive Wald gives `0` width at `0/50` and `-0.0188` at `1/50` |
| Baseline encounter (`1100 HP`, `71 dmg`, `N = 2,500`) | `51.20%` `[49.24%, 53.16%]`, `p50 = 24.25 s` | MEASURED | Lands inside `45%-55%` target band with `+/-1.96 pp` half-width |
| 1D sensitivity sweep (`800 -> 1400` enemy HP) | `90.7% -> 15.9%` (strictly monotonic) | MEASURED | Smoothly crosses the `45%-55%` band around `1100 HP` |
| Candidate `+35%` boss damage regression (`N = 2,500`) | `51.2% -> 9.8%`, `FAIL` (`3` alerts, disjoint CIs) | MEASURED | Flags win-rate collapse plus `p50` and `p90` survival duration shifts |
| Candidate equivalent build, new seed (`N = 2,500`) | `delta = -1.84 pp`, `PASS` (`0` alerts, overlapping CIs) | MEASURED | Zero false-positive alerts under independent RNG seed |
| 10,000 Monte Carlo boss runs throughput | `11.13 ms` (~`898,869` runs/s) | MEASURED | `p50 = 24.00 s`, `p99 = 31.75 s` (Apple Silicon laptop class) |

## Code walk-through

The Wilson score confidence interval and statistically gated regression comparator in `BalanceMonteCarlo.swift`:

```swift
public static func wilsonInterval(
    successes: Int,
    trials: Int,
    z: Double = z95
) -> WilsonInterval {
    let n = Double(trials)
    let pHat = Double(successes) / n
    let z2 = z * z
    let denom = 1.0 + z2 / n
    let center = (pHat + z2 / (2.0 * n)) / denom
    let radical = sqrt((pHat * (1.0 - pHat)) / n + z2 / (4.0 * n * n))
    let margin = (z / denom) * radical

    return WilsonInterval(
        successes: successes,
        trials: trials,
        proportion: pHat,
        lower: Swift.max(0.0, center - margin),
        upper: Swift.min(1.0, center + margin),
        zScore: z
    )
}

// Inside BalanceMonteCarloEngine.compare(baseline:candidate:tolerance:):
let winDelta = candidate.winRate.proportion - baseline.winRate.proportion
let ciOverlaps = candidate.winRate.overlaps(baseline.winRate)
let significantWinShift = (!tolerance.requireDisjointWilsonCI || !ciOverlaps)
    && abs(winDelta) > tolerance.maxWinRateDelta
```

By shifting the interval center slightly toward `0.5` by `z^2 / (2n)` and dividing by `1 + z^2 / n`, the Wilson score interval naturally produces asymmetric, bounded intervals near `0%` and `100%`. Pairing `abs(winDelta) > tolerance.maxWinRateDelta` with `!ciOverlaps` ensures CI neither cries wolf on small-sample noise nor fires trivial alerts on tiny 0.3% shifts when `N` is huge.

## Pitfalls

1. **Using naive Wald confidence intervals (`p +/- 1.96 * SE`).** When a rare mechanic or lethal boss produces `0/50` wins, Wald reports `[0.00, 0.00]`, falsely claiming 100% certainty that win-rate is literally zero. At `1/50`, Wald reports `[-0.0188, 0.0588]`, an impossible negative probability. Always use the Wilson score interval.
2. **Running too few trials for the sensitivity you want.** With only `N = 100` trials around a 50% win-rate, the 95% CI spans `+/-9.6 pp` (`[40.4%, 59.6%]`), so a real 6 pp nerf is completely invisible. Use `requiredSampleSize(marginOfError:)` to pick `N` up front (e.g., `N = 2,401` for `+/-2 pp`).
3. **Sharing wall-clock randomness (`Int.random` / `drand48`) across trials.** Unseeded simulations make regression failures impossible to reproduce locally. Derive each trial's `SplitMix64` state from `(seed, trialIndex)` so any failing trial index can be replayed in isolation.
4. **Checking only win-rate and ignoring duration percentiles.** A tuning tweak that simultaneously buffs both player DPS and boss damage by +40% can leave win-rate unchanged at 50% while slashing median fight time (`p50`) in half and making combat feel frantic. Always gate `p50` and `p90` duration alongside win-rate.
5. **Reusing the exact same RNG seed without testing seed variance.** Comparing baseline and candidate only on identical seeds can mask subtle threshold jitter; always verify your gate passes when baseline is re-run under a fresh seed (`altSeedReport`).

## How we test it

Compile and run the 12 self-contained checks, and optionally regenerate `media/monte-carlo.png`:

```sh
swiftc -O -swift-version 5 BalanceMonteCarlo.swift main.swift -o /tmp/t_mc && /tmp/t_mc && rm -f /tmp/t_mc
/opt/homebrew/bin/python3 -B render.py
```

The test suite verifies:
- Exact linear-interpolated `p10`/`p50`/`p90`/`p99`, mean, and sample standard deviation on `[1...101]`.
- Wilson 95% CI on `50/100` matches `[0.404, 0.596]` within `1e-3`.
- Wilson 95% CI on extremes `0/50` and `50/50` stays strictly inside `[0, 1]` with positive width while naive Wald collapses to zero width or overshoots negative.
- `requiredSampleSize` scales by ~4x (`601 -> 2,401`) when halving margin of error from 4% to 2%.
- 1D sensitivity sweep over `enemyMaxHP` (`800 -> 1400`) monotonically decreases player win-rate.
- Baseline encounter lands inside the `45%-55%` balance band with tight CI.
- Regression gate passes identical baseline and equivalent build under a different seed (0 false alerts), and cleanly flags both `+35%` enemy damage buffs and `-35%` enemy damage nerfs.
- Seeded multi-trial runner is 100% bitwise deterministic, and 10,000 full boss encounters complete in ~11 ms on Apple Silicon laptop class hardware.

## Try this

1. Add a 2D sweep grid over `(enemyMaxHP, enemyAttackDamage)` in `main.swift` and find every parameter pair whose Wilson 95% CI lies completely inside `[0.45, 0.55]`, then compare their `p50` fight durations to see the trade-off between "tanky slow boss" and "glass-cannon fast boss".
2. Change `trials` in the regression comparison from `2_500` down to `200` and apply a subtle `+8%` enemy damage buff; observe how the wider Wilson intervals overlap and suppress the alert until you raise `trials` back toward `requiredSampleSize(marginOfError: 0.02)`.
3. Replace `simulateBossEncounter` with a gacha/loot-box pity-timer simulation returning `TrialOutcome(won: pulledFeatured, durationSeconds: Double(pullsUsed))` and verify `p50`/`p90`/`p99` pulls-to-featured under hard pity at pull 90.
