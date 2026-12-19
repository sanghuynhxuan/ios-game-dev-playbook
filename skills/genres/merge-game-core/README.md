# Merge Game Core

## What it is

A deterministic grid-based merge game simulation engine in Swift (6x5 board by default). It implements category-and-tier merging (`tier 1..maxTier`), a time-windowed chain-merge combo bonus tracker, an energy-gated spawner with fractional `dt` recharge, a multi-item customer order queue with coin payouts, a strict board-full deadlock detector, and an autonomous greedy merge bot that validates economy pacing across sequences of orders.

## When to use / when not

Use this pattern for casual merge-2 puzzle games (bakery/cafe/town builders, inventory synthesizers, mobile hybrid-casual loops) where you want a pure simulation layer decoupled from drag-and-drop UI so you can soak-test economy pacing, energy drain, and board congestion offline.

Do not use it when:
- your core mechanic is merge-3 or match-3 with gravity cascades and swapping: use a cluster/flood-fill board solver rather than pairwise drag-to-merge slots;
- items occupy irregular polyomino footprints (2x1, 2x2) like backpack-grid roguelikes: store occupancy bitmasks per item rather than a flat `[MergeItem?]` array;
- you need real-time server-authoritative inventory sync across devices: pair this deterministic model with an append-only action log and server timestamp validation for offline energy recharge.

## How it works

1. **Grid & pairwise merge rule**: The board stores `cols * rows` optional `MergeItem(category, tier)` slots. `merge(from:to:)` succeeds only when `src != dst`, both slots hold the same `category` and `tier`, and `tier < config.maxTier`. On success, `src` becomes `nil` and `dst` upgrades to `tier + 1`.
2. **Chain-merge combo bonus**: Each merge checks `comboTimer > 0`. If active, `comboCount` increments and awards `(comboCount - 1) * promoted.tier` bonus coins; otherwise `comboCount` resets to `1`. Stepping `dt` decays `comboTimer` and resets `comboCount` to `0` once the `comboWindowSeconds` window expires.
3. **Energy spawner & `dt` recharge**: `spawnItem(category:)` deducts `energyCostPerSpawn` (refusing cleanly when `energy < cost` or the board is full) and places a tier-1 item (with seeded `tier2LuckyChance` for tier-2) on the first open slot. `step(dt:)` accumulates fractional time into `energyRechargeAccumulator` and grants `+1` energy per `energyRechargeSeconds`, clamping cleanly at `maxEnergy`.
4. **Customer order queue & deadlock detection**: `matchPositions(for:)` scans for distinct board cells covering every required `(category, tier)` (including duplicate requirements like two tier-2 breads). `fulfillOrder(at:)` atomically clears matched cells and grants `coinReward`. `isDeadlocked` returns `true` strictly when `emptyCells.isEmpty && findMergeablePairs().isEmpty` (note that duplicate max-tier items cannot merge and count toward deadlock).
5. **Greedy merge bot**: Repeatedly fulfills any ready order, merges pairs advancing the active order's missing tiers (or clears any pair when `<= 4` cells remain free), taps the spawner for the needed category, or steps `dt` to recharge energy.

Tuning parameters and measured behavior (Apple Silicon laptop class, release build `-O`, 6x5 board, 20 seeded bot sessions completing 10 customer orders each):

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| Board size / categories / `maxTier` | `6x5` (30 cells), `3` categories, tier `6` | GUESS | Standard mobile merge-2 layout |
| `maxEnergy` / `energyRechargeSeconds` | `20` energy / `2.0 s` per tick | GUESS | Fast arcade recharge cadence for soak testing |
| `tier2LuckyChance` / `comboWindowSeconds` | `12%` / `4.0 s` | GUESS | Occasional tier-2 drops and 4-second chain window |
| Average spawns per 10-order session | `49.2` spawns | MEASURED | Across 20 distinct seeds |
| Average merges per 10-order session | `35.4` merges | MEASURED | ~0.72 merges per spawned item |
| Average coins / peak combo streak | `1087.1` coins / `26` max combo | MEASURED | Includes order payouts + chain-merge bonuses |
| Simulated session time / deadlocks | `60.4 s` avg / `0 / 20` deadlocks | MEASURED | Greedy bot never deadlocks on 6x5 board |
| 20 complete 10-order bot sessions | `11.12 ms` total (`0.56 ms` / session) | MEASURED | Apple Silicon laptop class, Swift `-O` |

## Code walk-through

Files: `MergeGame.swift` (board, merge rules, combo tracker, spawner + recharge, orders, deadlock detector, greedy bot), `main.swift` (12 assertions, `--stats`).

Merge validation, combo payout, and strict deadlock detection sit cleanly in `MergeGame.swift`:

```swift
@discardableResult
public mutating func merge(from src: BoardPos, to dst: BoardPos) -> MergeOutcome? {
    guard canMerge(from: src, to: dst), let a = item(at: src) else {
        return nil
    }
    let promoted = MergeItem(category: a.category, tier: a.tier + 1)
    setItem(nil, at: src)
    setItem(promoted, at: dst)
    totalMerges += 1

    if comboTimer > 0 {
        comboCount += 1
    } else {
        comboCount = 1
    }
    comboTimer = config.comboWindowSeconds
    if comboCount > maxComboSeen { maxComboSeen = comboCount }

    let bonus = comboCount >= 2 ? (comboCount - 1) * promoted.tier : 0
    coins += bonus
    return MergeOutcome(mergedItem: promoted, comboCount: comboCount, comboBonusCoins: bonus)
}

public func findMergeablePairs() -> [(BoardPos, BoardPos)] {
    var buckets: [MergeItem: [BoardPos]] = [:]
    for r in 0..<rows {
        for c in 0..<cols {
            if let it = cells[r * cols + c], it.tier < config.maxTier {
                buckets[it, default: []].append(BoardPos(c, r))
            }
        }
    }
    // ... sorted deterministically by category and tier ...
}

public var isDeadlocked: Bool {
    emptyCells.isEmpty && findMergeablePairs().isEmpty
}
```

Filtering `it.tier < config.maxTier` inside `findMergeablePairs()` ensures that a full board containing two max-tier items is accurately flagged as deadlocked instead of falsely claiming a merge is available.

## Pitfalls

- **Matching duplicate order requirements against the same board cell**: If a customer asks for two `(bakery, tier 2)` items and you check `cells.contains(req)` per requirement independently, a single item satisfies both slots. Always track a `used: Set<BoardPos>` set while matching order items.
- **Ignoring max-tier items in deadlock detection**: Checking only whether two identical `(category, tier)` items exist on a full board misses the case where those two items are already at `maxTier` and cannot legally merge.
- **Losing fractional recharge time on short `dt` ticks**: Calling `step(dt: 1.0/60.0)` and flooring `Int(dt / rechargeSeconds)` grants zero energy forever. Accumulate remainder seconds in `energyRechargeAccumulator` and reset the accumulator to `0` once `energy == maxEnergy`.
- **Over-merging past an active order's requested tier**: A naive bot (or auto-merge helper) that blindly merges every pair on the board upgrades two needed tier-3 items into an unwanted tier-4 item, wasting energy and clogging the board. Check `it.tier < neededMaxTier[it.category]` before merging.
- **Non-deterministic pair selection from dictionary iteration**: Iterating `buckets.keys` directly in Swift produces a different merge order every process launch. Always sort keys by `(category, tier)` before returning `findMergeablePairs()`.

## How we test it

Compile and run the 12 verification checks:

```sh
swiftc -O -swift-version 5 MergeGame.swift main.swift -o /tmp/t_merge && /tmp/t_merge && rm -f /tmp/t_merge
```

Optional economy soak-test stats:

```sh
swiftc -O -swift-version 5 MergeGame.swift main.swift -o /tmp/t_merge && /tmp/t_merge --stats && rm -f /tmp/t_merge
```

The 12 assertions verify: tier-1 + tier-1 merge promoting destination and clearing source, rejection of mismatched tier / mismatched category / self-merge, refusal of max-tier merges, chain-merge combo streak increment and window expiration reset, energy deduction and 0-energy spawn stop, fractional `dt` energy recharge and `maxEnergy` clamp, order fulfillment clearing exact required items and awarding coins, rejection of incomplete orders (including duplicate item checks), full-board-with-merge returning `isDeadlocked == false`, full-board-with-no-legal-merges (including max-tier pairs) returning `isDeadlocked == true`, autonomous greedy bot completing 10 orders with 0 deadlocks, and exact seed determinism across full bot sessions.

## Try this

1. Shrink the board in `runStats()` from `6x5` (30 cells) down to `3x3` (9 cells) and re-run `--stats`: observe at what board size `deadlocks` rises above `0` and add a "sell lowest-tier non-needed item" escape hatch.
2. Raise `tier2LuckyChance` from `0.12` to `0.35` and compare `avgSpawns`, `avgMerges`, and `avgSimSec` across 20 runs to quantify how lucky spawner upgrades speed up order pacing.
3. Add a cooldown timer per spawner category (e.g., 10 taps before a 15-second rest) and update `runGreedyBot` to switch to the second order in `orders` while the primary category cools down.
