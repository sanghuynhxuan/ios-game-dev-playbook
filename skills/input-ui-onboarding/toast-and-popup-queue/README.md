# toast-and-popup-queue

## What it is

A deterministic priority notification queue that separates blocking modal popups (strictly one visible at a time) from non-blocking HUD toasts (bounded visible slots, default 2). It handles priority ordering with FIFO tie-breaking, duplicate key collapsing, per-category cooldowns, global burst rate limiting (minimum spacing plus a token bucket), gameplay-context suppression during combat or cutscenes, and time-to-live (TTL) expiry so stale alerts drop quietly instead of popping minutes late.

## When to use / when not

Use this whenever multiple game systems (loot drops, achievements, level-ups, daily login promos, connection errors) can fire during the same frame or during intense gameplay. It guarantees players never get buried under five overlapping modals or distracted by a shop banner mid-boss-fight.

Do not use this for synchronous, frame-locked combat telegraphing (damage numbers, parry flashes, boss cast bars). Those belong directly in the HUD combat layer without rate limiting or modal deferral.

## How it works

Each incoming `NotificationRequest` passes through four deterministic gates before reaching the screen:

1. **Suppression drop check**: If the game is in `.activeCombat` or `.cutscene` and the policy is `.dropWhileSuppressed`, the item is dropped immediately. Items marked `.deferWhileSuppressed` enter the pending queue and wait; `.critical` items default to `.allowAlways` and bypass suppression.
2. **Deduplication**: If `dedupeKey` matches a pending item (or an active toast), `collapseCount` increments and the title/body updates in place instead of spawning a second slot.
3. **Per-category cooldown**: Non-critical items track `now - lastCategoryAccepted[category]`. Rapid repeats inside the cooldown window return `.rejectedCooldown(remaining:)`.
4. **Priority + FIFO insertion and dispatch**: Pending queues stay sorted by descending `priority` (`.critical > .high > .normal > .low`), inserting equal-priority items at the back of their priority band so FIFO order holds. On every `step(dt:)`, expired pending items (`now - enqueuedAt > ttl`) are purged, active toast timers count down, and the token bucket refills (`tokens = min(capacity, tokens + dt * refillPerSec)`).

Dispatch respects both `globalMinInterval` and `tokens >= 1.0` for non-critical items. For example, a 4-toast burst with `globalMinInterval = 0.5 s`, `tokenBucketCapacity = 2.0`, and `refillPerSec = 0.5` dispatches smoothly at `t = 0.00 s`, `0.50 s`, `2.00 s`, and `4.00 s` instead of stacking all four in one frame.

| Parameter / Metric | Value | Tag | Notes |
|---|---|---|---|
| `maxVisibleToasts` | `2` slots | GUESS | Keeps top HUD clear on phone screens |
| `globalMinInterval` | `0.35 s` to `0.50 s` | GUESS | Prevents two popups animating on the same frame |
| `tokenBucketCapacity` | `3.0` tokens | GUESS | Allows short burst before pacing kicks in |
| `tokenBucketRefillPerSec` | `1.0` token/s | GUESS | Steady-state cadence under heavy event fire |
| `categoryCooldowns["coin_bonus"]` | `2.0 s` | GUESS | Stops pickup chains from spamming bonus toasts |
| `ttl` (toasts / modals) | `15.0 s` / `30.0 s` | GUESS | Drops stale rewards if player stays in combat |
| 4-toast burst spacing (cap 2, refill 0.5/s) | `0.00, 0.50, 2.00, 4.00 s` | MEASURED | Verified across 60 `0.1 s` simulation steps |
| Throughput (10,000 enqueue+step ops) | `11.79 ms` (`1.18 us/op`) | MEASURED | Apple Silicon laptop class (`swiftc -O`) |

## Code walk-through

The core dispatch loop enforces one active modal, bounded toast slots, gameplay-context gating, and global rate limits in one predictable pass:

```swift
private mutating func dispatchReady() {
    // 1. Blocking modal slot (strictly one visible at a time).
    if activeModal == nil {
        if let idx = pendingModals.firstIndex(where: { isAllowedInCurrentContext($0) }) {
            let candidate = pendingModals[idx]
            if canDispatchUnderRateLimit(candidate) {
                pendingModals.remove(at: idx)
                consumeRateLimit(for: candidate)
                activeModal = candidate
                stats.dispatchedModals += 1
                dispatchHistory.append((time: now, id: candidate.id, channel: .modal, title: candidate.title))
            }
        }
    }

    // 2. Non-blocking HUD toast slots (up to maxVisibleToasts).
    while activeToasts.count < config.maxVisibleToasts {
        guard let idx = pendingToasts.firstIndex(where: { isAllowedInCurrentContext($0) }) else {
            break
        }
        let candidate = pendingToasts[idx]
        guard canDispatchUnderRateLimit(candidate) else {
            break
        }
        pendingToasts.remove(at: idx)
        consumeRateLimit(for: candidate)
        activeToasts.append(ActiveToast(item: candidate, remaining: candidate.displayDuration))
        stats.dispatchedToasts += 1
        dispatchHistory.append((time: now, id: candidate.id, channel: .toast, title: candidate.title))
    }
}
```

Because `pendingModals` and `pendingToasts` are kept priority-sorted on insertion, scanning with `firstIndex(where:)` always picks the highest-priority, earliest-enqueued eligible item without re-sorting every frame.

## Pitfalls

1. **Blocking critical errors behind combat suppression.** If a network disconnect or save-failure dialog obeys `.deferWhileSuppressed`, the player fights for three minutes only to lose progress silently. Always give `.critical` items `.allowAlways` and bypass rate limits.
2. **Forgetting TTL on deferred rewards.** A "Flash Offer" or "Combo Milestone" queued during a long boss fight looks broken if it pops four minutes later in the pause menu. Expire pending items before flushing on context change.
3. **Checking category cooldown before deduplication.** If cooldown runs first, collecting 10 gold coins in 1 second rejects coins 2 through 10 instead of updating the active `"+10 Gold"` toast to `"+100 Gold"`. Always merge duplicate keys before enforcing cooldowns.
4. **Unbounded pending arrays.** A bug that fires an event every frame can grow `pendingToasts` forever. Cap both pending queues and evict only strictly lower-priority items on overflow.
5. **Using wall-clock `Date()` inside queue logic.** Reading system time directly makes burst pacing and TTL expiry flaky in tests and breaks pause menus. Advance a deterministic `now` clock via explicit `step(dt:)`.

## How we test it

Compile and run the 14 deterministic checks:

```bash
swiftc -O -swift-version 5 NotificationQueue.swift main.swift -o /tmp/t_toast && /tmp/t_toast && rm -f /tmp/t_toast
```

The test suite verifies: high-priority modal preemption over queued lower-priority modals, exact FIFO ordering within equal priority, duplicate key collapsing and in-place toast updates, per-category cooldown rejection and recovery, global minimum interval and token-bucket burst spacing, combat suppression and post-combat flush, critical modal bypass during combat, TTL expiry cleanup, strict `maxVisibleToasts` enforcement and slot promotion, and bit-identical determinism across repeated runs.

## Try this

1. Add a `preemptActiveModalIfCritical` flag that pushes an active low-priority modal back to the front of `pendingModals` when a `.critical` modal arrives, then assert the displaced modal resumes after the error is dismissed.
2. Change `tokenBucketRefillPerSec` from `0.5` to `2.0` in the burst test and measure how the 4-toast dispatch timestamps compress.
3. Add a `.cutscene` policy that allows `.toast` subtitles (`category == "subtitle"`) while still deferring achievements, and write a `check(...)` assertion for it.
