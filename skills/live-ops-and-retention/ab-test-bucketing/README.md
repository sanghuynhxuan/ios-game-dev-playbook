# ab-test-bucketing

![Deterministic A/B Bucketing](media/bucketing.png)

## What it is

A dependency-free Swift A/B and multivariate experiment bucketing engine built on a 64-bit FNV-1a hash plus a SplitMix64 avalanche finalizer. It maps `"\(salt):\(experimentId):\(userId)"` uniformly onto `[0, 10000)` basis points, supports arbitrary weighted splits (50/50, 70/20/10, holdouts), ramps traffic allocation monotonically (10% -> 20% -> 50% -> 100%) with zero reassignment churn, isolates overlapping monetization experiments via mutual-exclusion layers, enforces instant kill-switch fallback to control, deduplicates exposure logging per session, and verifies uniformity with a Pearson chi-squared test across 100,000 synthetic users.

## When to use / when not

Use this whenever you need deterministic, stateless, offline-capable experiment assignment that produces identical buckets on client and server without storing a per-user assignment table in a database. It is ideal for gameplay tuning, UI layout tests, onboarding flows, and pricing experiments where mutual exclusion and clean exposure logging matter.

Do not use client-only bucketing for server-authoritative anti-cheat thresholds or competitive fairness rules where a modified client could spoof its variant. Also do not use static hash bucketing for contextual bandits or dynamic reinforcement learning that must shift a player's policy mid-session based on live reward feedback.

## How it works

Each assignment evaluates four ordered gates:

1. **Kill-switch gate**: If `experiment.enabled == false`, return `controlVariantId` with status `.disabledKillSwitch` and emit zero exposure events.
2. **Mutual-exclusion layer gate**: If the experiment belongs to a `MutualExclusionLayer`, hash `"\(layer.salt):\(layer.id):\(userId)"` into `[0, 10000)` and check whether the user lands inside this experiment's non-overlapping `LayerSlot` range. Any user outside the slot receives `controlVariantId` with `.excludedByLayer`, guaranteeing two monetization tests in the same layer never collide on the same player.
3. **Monotonic traffic allocation gate**: Hash `"\(exp.salt):gate:\(exp.id):\(userId)"` into `gateBps in [0, 10000)`. The player is enrolled only if `gateBps < allocationBps`.
4. **Independent weighted variant selection**: Hash `"\(exp.salt):\(exp.id):\(userId)"` into `variantBps in [0, 10000)` and walk cumulative variant weights (which must sum to `10,000` bps). Modulo bias for `10,000` over `2^64` is `< 5.4e-16`. Because `variantBps` is completely independent of `allocationBps`, ramping traffic up from 10% to 50% to 100% never moves an already-enrolled player into a different variant.

Uniformity is checked with Pearson's chi-squared statistic `chi2 = sum((O_i - E_i)^2 / E_i)`, using exact survival p-values `erfc(sqrt(chi2 / 2))` for `df = 1` and `exp(-chi2 / 2)` for `df = 2`.

Configuration defaults and measured outputs over 100,000 synthetic players (Apple Silicon laptop class):

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| Basis-point resolution | `10,000` bps (0.01% steps) | GUESS | Fine enough for 0.1% holdouts and gradual canary ramps |
| Initial canary ramp | `1,000` bps (10%) | GUESS | Safe starting exposure before ramping to 20%, 50%, 100% |
| Significance threshold (`alpha`) | `0.05` (`chi2 < 3.841` df=1, `< 5.991` df=2) | GUESS | Standard SRM (sample ratio mismatch) alarm threshold |
| 50/50 split (`onboarding_hud_v2`) | `50,190 / 49,810` (`chi2 = 1.444`, `p = 0.229`) | MEASURED | Passes uniformity check (`p > 0.05`) over 100,000 users |
| 70/20/10 split (`daily_reward_curve`) | `69,992 / 20,052 / 9,956` (`chi2 = 0.330`, `p = 0.848`) | MEASURED | Within 0.06% of every target weight (`p > 0.05`) |
| Cross-salt independence (50k users) | `chi2 = 3.247` (df=3, critical `7.815`) | MEASURED | Two different salts produce statistically uncorrelated buckets |
| Ramp churn (`10% -> 20% -> 50% -> 100%`) | `0` reassigned, `0` dropped (`0.00%` churn) | MEASURED | Every enrolled player retains their exact original variant |
| Mutual-exclusion collisions (20k users) | `0` collisions (`9,927` / `10,073` split) | MEASURED | Every user enters at most one experiment in `monetization_layer` |
| 100,000 `assign` lookups | `51.81 ms` (~1,930,000 lookups/s) | MEASURED | ~0.52 us per lookup (Apple Silicon laptop class) |

## Code walk-through

The SplitMix64-finalized hash and two-hash monotonic ramp inside `ABTestBucketing.swift`:

```swift
public func fnv1aSplitMix64(_ input: String) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for b in input.utf8 {
        h ^= UInt64(b)
        h &*= 0x00000100000001b3
    }
    h ^= h >> 30
    h &*= 0xbf58476d1ce4e5b9
    h ^= h >> 27
    h &*= 0x94d049bb133111eb
    h ^= h >> 31
    return h
}

public func bucketBasisPoints(salt: String, experimentId: String, userId: String) -> Int {
    let h = fnv1aSplitMix64("\(salt):\(experimentId):\(userId)")
    return Int(h % 10_000)
}

// Inside ABTestEngine.assign(experimentId:userId:):
let gateBps = bucketBasisPoints(salt: "\(exp.salt):gate", experimentId: exp.id, userId: userId)
guard gateBps < exp.allocationBps else {
    return AssignmentResult(
        experimentId: exp.id, variantId: exp.controlVariantId,
        status: .outsideTrafficAllocation, gateBps: gateBps, variantBps: -1
    )
}

let variantBps = bucketBasisPoints(salt: exp.salt, experimentId: exp.id, userId: userId)
var cumulative = 0
var chosen = exp.controlVariantId
for v in exp.variants {
    cumulative += v.weightBps
    if variantBps < cumulative { chosen = v.id; break }
}
```

Plain FNV-1a has poor avalanche on short sequential user IDs like `"user_1"`, `"user_2"`, `"user_3"`; running the SplitMix64 finalizer mixes every output bit evenly before taking `% 10_000`. Using `"\(exp.salt):gate"` for the allocation check and `exp.salt` for variant selection guarantees that changing `allocationBps` never rescales or shuffles variant boundaries.

## Pitfalls

1. **Rescaling a single hash when ramping traffic.** Computing `variantBps = (gateBps * 10_000) / allocationBps` looks tempting, but bumping allocation from 20% to 50% reassigns ~60% of already-enrolled users into different variants and destroys experiment validity. Always hash enrollment and variant selection with separate salts.
2. **Using Swift's built-in `String.hashValue`.** Swift intentionally seeds `Hasher` randomly on every process launch to prevent hash-flooding attacks. Using `hashValue` re-buckets every player every time the app restarts. Always implement an explicit fixed algorithm like FNV-1a + SplitMix64.
3. **Reusing the same salt across experiments.** Hashing `"\(userId)"` directly without a unique per-experiment `salt` puts the exact same 50% of players into Treatment for every experiment you ever launch, creating severe novelty and carryover bias.
4. **Logging exposures at app launch instead of point of interaction.** If you log `experiment_exposed` on boot for a store pricing test that only 15% of players ever open, the other 85% dilute your conversion metric and slash statistical power. Call `assignAndTrack` right when the player actually enters the shop screen, and deduplicate per session.
5. **Running overlapping monetization tests without a mutual-exclusion layer.** Putting a player simultaneously in a "-20% gem pack" test and a "Battle Pass +2 tiers" test makes revenue attribution impossible. Partition conflicting experiments into disjoint `LayerSlot` ranges inside one `MutualExclusionLayer`.
6. **Ignoring Sample Ratio Mismatch (SRM).** If a 50/50 split observes 51.5% / 48.5% over 50,000 users, `chi2` explodes past 40 (`p < 1e-10`), almost always indicating a crash in one variant, bot filtering bug, or broken exposure hook. Automate chi-squared checks on every experiment.

## How we test it

Compile and run the 12 self-contained checks (and optionally dump chart data + regenerate `media/bucketing.png`):

```sh
swiftc -O -swift-version 5 ABTestBucketing.swift main.swift -o /tmp/t_ab && /tmp/t_ab && rm -f /tmp/t_ab
/opt/homebrew/bin/python3 -B render.py
```

The test suite verifies:
- Identical `(userId, experimentId)` inputs always yield identical variants across 2,000 players.
- Two experiments with different salts are statistically independent across 50,000 users (`chi2 < 7.815`).
- 50/50 split over 100,000 users passes Pearson chi-squared (`p > 0.05`).
- 70/20/10 split and 10%/90% holdout match targets within 0.5% and pass chi-squared (`p > 0.05`).
- Ramping allocation `10% -> 20% -> 50% -> 100%` and ramping back down `50% -> 20%` produces 0 variant reassignments (0.00% churn).
- `monetization_layer` enforces 0 collisions across 20,000 players between `store_bundle_price` and `battlepass_tier_offer`.
- Kill-switch disables an experiment cleanly to control without emitting exposures, exposure tracking deduplicates per session, invalid weights/overlapping slots are rejected, and full sweeps are deterministic.

## Try this

1. Deliberately break the two-hash design by replacing `variantBps` with `(gateBps * 10_000) / exp.allocationBps`, re-run the ramp check, and measure what percentage of previously enrolled players flip variants when ramping from 20% to 50%.
2. Add a third experiment `starter_pack_banner` with `LayerSlot(range: 7_500..<10_000)` by shrinking `battlepass_tier_offer` to `5_000..<7_500`, then verify 0 collisions and a 50% / 25% / 25% layer split across 20,000 players.
3. Remove the SplitMix64 finalizer from `fnv1aSplitMix64` (returning raw FNV-1a) and run the 50/50 and 70/20/10 chi-squared checks on sequential IDs `"user_0"` .. `"user_99999"` to observe how raw FNV-1a bias compares.
