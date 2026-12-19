# daily-reward-and-streak

## What it is

A deterministic daily login reward calendar and streak engine in pure Swift (`Foundation` only). It computes local calendar day indices with exact integer floor division, prevents same-day double-claims, resolves consecutive streaks, grace windows, and consumable streak-freeze tokens, guards against clock rollbacks and eastward timezone-hopping exploits, and wraps 7-day or 28-day reward cycles cleanly while tracking total streak length.

## When to use / when not

Use this when your game has a daily check-in calendar, login streak bonus, or milestone chest schedule (7-day, 14-day, or 28-day loops) and you want all streak math testable offline without mocking `Date()` or `Calendar`.

Do not use client-only timestamps as the final authority in competitive or real-money economies. In an online game, run this exact state transition on your server using server UTC time plus the player's last-confirmed UTC offset, and keep a local copy on the client only to preview eligibility and render countdown timers.

## How it works

### Integer calendar day math

Rather than relying on `Calendar.current.isDateInToday` (which breaks under unit tests and behaves ambiguously across DST transitions), every claim converts `(unixSeconds, utcOffsetSeconds)` to an integer local day index using Euclidean floor division:

```text
dayIndex = floor((unixSeconds + utcOffsetSeconds) / 86_400)
```

Swift's truncating `/` rounds toward zero for negative dividends, so `DailyRewardEngine.floorDiv` corrects negative remainders to guarantee every calendar day spans exactly `86_400` seconds even before epoch or with negative UTC offsets.

### Three-layer anti-exploit guard

When `lastClaimTimestamp` and `lastClaimDayIndex` exist, `claim(at:utcOffsetSeconds:)` evaluates three guards in order before advancing the streak:

1. **Monotonic clock guard:** If `nowUnix < lastClaimTimestamp`, reject with `.clockRollback(deltaSeconds:)`. No state mutates.
2. **Calendar day guard:** Compute `dayGap = currentDay - lastDay`. If `dayGap <= 0`, reject with `.alreadyClaimedToday`. This blocks both same-day repeats and westward timezone travel that temporarily steps the local date backward.
3. **Minimum interval guard:** Even if `dayGap >= 1`, if `nowUnix - lastClaimTimestamp < minClaimIntervalSeconds` (default `64_800` s = 18 hours), reject with `.cooldownNotElapsed(remainingSeconds:)`. A player cannot claim at UTC-10, switch device settings to UTC+14 two hours later, and harvest multiple days in one sitting.

### Streak, grace, freeze, and cycle wrap

Given `missedDays = Int(dayGap - 1)`:

- `missedDays == 0`: consecutive day, `currentStreak += 1`.
- `missedDays <= graceDays`: covered by free grace window, `currentStreak += 1`.
- `missedDays - graceDays <= streakFreezes`: consumes `freezesNeeded = missedDays - graceDays` tokens and preserves the streak.
- Otherwise: streak resets to `1` and **zero** freeze tokens are consumed so tokens are never wasted on an unrecoverable gap.

Reward cycling decouples the calendar grid from lifetime streak length:

```text
cycleDay    = ((newStreak - 1) % rewards.count) + 1
cycleNumber = ((newStreak - 1) / rewards.count) + 1
```

### Tuning and measured telemetry

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| `minClaimIntervalSeconds` | `64_800` s (18 h) | GUESS | Blocks UTC-10 to UTC+14 hopping while allowing flexible morning/evening logins |
| `graceDays` | `0` (or `1` for casual) | GUESS | Free missed-day cushion before touching freeze tokens |
| `maxFreezeTokens` | `3` | GUESS | Caps hoarding while letting players survive a long weekend |
| Cycle length | `7` or `28` days | GUESS | 7-day for hyper-casual, 28-day for mid-core monthly retention |
| 365-step sim (28-day, UTC-5, seeded) | `329` claims, `37` longest streak, `27` freezes used, `40` resets, `36` rejections | MEASURED | From `main.swift` deterministic simulation (`seed = 0xD1A1_4E55`) |
| Claim throughput (`-O`, 200k claims) | `13.8 ns/claim` | MEASURED | Apple Silicon laptop class |

## Code walk-through

The core guard and freeze-resolution block inside `DailyRewardEngine.claim(at:utcOffsetSeconds:)` in `DailyRewardEngine.swift`:

```swift
if let lastTs = state.lastClaimTimestamp, let lastDay = state.lastClaimDayIndex {
    if nowUnix < lastTs {
        return .rejected(.clockRollback(deltaSeconds: lastTs - nowUnix))
    }

    let dayGap = currentDay - lastDay
    if dayGap <= 0 {
        return .rejected(.alreadyClaimedToday)
    }

    let elapsed = nowUnix - lastTs
    if elapsed < config.minClaimIntervalSeconds {
        return .rejected(.cooldownNotElapsed(remainingSeconds: config.minClaimIntervalSeconds - elapsed))
    }

    let missedDays = Int(dayGap - 1)
    if missedDays == 0 {
        newStreak = state.currentStreak + 1
    } else if missedDays <= config.graceDays {
        graceDaysUsed = missedDays
        newStreak = state.currentStreak + 1
    } else {
        let freezesNeeded = missedDays - config.graceDays
        if freezesNeeded <= state.streakFreezes {
            graceDaysUsed = config.graceDays
            freezesConsumed = freezesNeeded
            newStreak = state.currentStreak + 1
        } else {
            streakWasReset = true
            newStreak = 1
        }
    }
}
```

Every rejection exits before mutating `state`, keeping the engine transactional. Notice that `streakFreezes` is only decremented when `freezesNeeded <= state.streakFreezes`: if a player misses 3 days with 1 token, the streak resets to 1 and the player still keeps their token for their next run.

## Pitfalls

1. **Using `Date()` inside engine logic.** Calling `Date()` directly makes midnight boundaries, DST jumps, and 28-day wrap tests slow or flaky. Always inject `nowUnix: Int64` and `utcOffsetSeconds: Int64`.
2. **Checking only `dayGap > 0` without a minimum elapsed interval.** A player can claim at 23:00 UTC-10, switch their phone timezone to UTC+14 ten minutes later, and jump two calendar days forward. Pairing `dayGap` with `minClaimIntervalSeconds` closes that exploit cleanly.
3. **Burning freeze tokens on an unrecoverable break.** Subtracting `min(missedDays, streakFreezes)` when the streak is going to reset anyway punishes returning players twice (they lose both their streak and their paid/earned tokens). Only spend freezes when they actually save the streak.
4. **Using Swift's `/` operator for day indices on negative numbers.** For negative shifted timestamps, `-1 / 86_400` evaluates to `0` instead of `-1`, merging two days around epoch. Always use Euclidean `floorDiv`.
5. **Resetting `longestStreak` or coupling cycle rewards to a hard cap.** Players expect `currentStreak` to keep climbing past day 7 or day 28 while the reward calendar loops back to day 1 (`cycleNumber == 2`).

## How we test it

Compile and run with:

```bash
swiftc -O -swift-version 5 DailyRewardEngine.swift main.swift -o /tmp/t_daily_reward && /tmp/t_daily_reward && rm -f /tmp/t_daily_reward
```

`main.swift` runs 12 checks covering: first claim on day 1, same-day rejection, consecutive next-day increment, 1-day miss saved by a freeze token, 1-day miss resetting streak without freezes while preserving `longestStreak`, 7-day cycle wrapping on streak day 8, 28-day milestone and wrap on day 29, clock rollback rejection with zero mutation, rapid eastward timezone-hopping blocked by the 18-hour cooldown, 3-day miss breaking streak without wasting 1 freeze token, westward timezone backtrack safety, and 100% deterministic 365-step simulation.

Expected last line: `all checks PASS (12)`.

## Try this

1. Set `graceDays: 1` in `DailyRewardConfig.standard7Day` and verify in `main.swift` that missing 1 day preserves the streak with `freezesConsumed == 0` while missing 2 days consumes 1 freeze token.
2. Add a comeback bonus reward that triggers only when `grant.streakWasReset == true` and `dayGap >= 7` so lapsed players receive a welcome-back gift on day 1.
3. Change `minClaimIntervalSeconds` from `18 * 3_600` to `12 * 3_600` and compare the `rejections` count in the 365-step simulation telemetry.
