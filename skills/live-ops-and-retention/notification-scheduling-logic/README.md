# notification-scheduling-logic

## What it is

A pure local-notification scheduling planner in Swift (`Foundation` only, zero `UserNotifications` dependency). Given a batch of candidate reminders with priorities, categories, desired Unix fire times, and player UTC offsets, it shifts night-time alerts out of quiet hours (handling midnight wrap-around and negative UTC offsets), filters opted-out categories, deduplicates by category, enforces daily and 7-day rolling weekly caps by priority, and cancels pending comeback reminders when the player returns to the app.

## When to use / when not

Use this before submitting requests to `UNUserNotificationCenter` (or an analytics/push backend) so every scheduled local notification obeys quiet hours, player opt-outs, and anti-spam frequency budgets. Keeping planning pure makes edge cases like 23:30 UTC-8 and 7-day rolling caps trivially unit-testable.

Do not use this to schedule time-critical real-time alerts that must wake the user during quiet hours (such as alarms or calendar meetings), and do not bypass OS-level notification permission checks when handing the output `ScheduledNotification` list to `UNUserNotificationCenter`.

## How it works

### Quiet-hours shift with midnight wrap-around

For each candidate `(desiredFireUnix, localUtcOffsetSec)`:

```text
localSec = desiredFireUnix + localUtcOffsetSec
localDay = floor(localSec / 86_400)
secOfDay = localSec - localDay * 86_400      // always in [0, 86_400)
```

Quiet hours are configured in local minutes of day (`startMinuteOfDay`, `endMinuteOfDay`). When `startSec > endSec` (the common overnight window such as `22:00` to `08:00`):

- If `secOfDay >= startSec` (e.g. `23:30`): shift to `(localDay + 1) * 86_400 + endSec - localUtcOffsetSec` (`08:00` next morning).
- If `secOfDay < endSec` (e.g. `02:15`): shift to `localDay * 86_400 + endSec - localUtcOffsetSec` (`08:00` same morning).
- Otherwise: keep `desiredFireUnix` untouched.

Because `localDay` uses Euclidean floor division, negative UTC offsets (like UTC-8, `-28_800` s) wrap cleanly across UTC midnight without off-by-one day bugs.

### Deterministic 4-stage pipeline

1. **Past & opt-out filter:** Drop candidates with `desiredFireUnix < nowUnix` or `category` in `optedOutCategories`. Filtered items never consume cap slots.
2. **Quiet-hours adjustment:** Compute each surviving candidate's effective `scheduledFireUnix` before capping, because a 23:30 notification shifted to 08:00 belongs to tomorrow's daily cap bucket, not today's.
3. **Category deduplication:** Within each `category`, retain the single winner ordered by `(priority desc, scheduledFireUnix asc, id asc)` and drop duplicates with `.deduplicatedByCategory(keptId:)`.
4. **Priority-first capping:** Sort candidates by `(priority desc, scheduledFireUnix asc, id asc)` and greedily accept each candidate only if:
   - The local calendar day count (including `recentDeliveredUnix` + already accepted) is `< dailyCap`.
   - Adding `scheduledFireUnix` keeps every 7-day (`604_800` s) rolling sliding window `<= weeklyCap`.

Finally, `cancelPendingOnAppReturn(scheduled:)` splits out reminders with `cancelOnAppReturn == true` (such as stamina-full or comeback nudges) when the player launches the game, while preserving persistent live-event reminders.

### Tuning and measured telemetry

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| Quiet hours window | `22:00` to `08:00` local | GUESS | Respects sleep hours across regions; expose a player toggle |
| `dailyCap` | `2` / local day | GUESS | Higher than 2-3/day increases iOS notification disable rates |
| `weeklyCap` | `7` / rolling 7 days | GUESS | Prevents fatigue across sustained play weeks |
| `deduplicateByCategory` | `true` | GUESS | Avoids stacking multiple "energy full" alerts |
| 24-candidate batch (6 cats, 1 opt-out, UTC-5) | `5` scheduled, `19` dropped, `2` quiet-shifted | MEASURED | From `main.swift` determinism test (`dailyCap=2, weeklyCap=6`) |
| Planning throughput (`-O`, 10k runs) | `5.18 us/plan` (24 candidates) | MEASURED | Apple Silicon laptop class |

## Code walk-through

The midnight-wrapping quiet-hours calculation in `NotificationPlanner.swift`:

```swift
public func adjustForQuietHours(
    desiredFireUnix: Int64,
    localUtcOffsetSec: Int64
) -> (fireUnix: Int64, shifted: Bool) {
    let qh = config.quietHours
    guard qh.enabled, qh.startMinuteOfDay != qh.endMinuteOfDay else {
        return (desiredFireUnix, false)
    }

    let localSec = desiredFireUnix + localUtcOffsetSec
    let localDay = Self.floorDiv(localSec, 86_400)
    let secOfDay = localSec - localDay * 86_400
    let startSec = Int64(qh.startMinuteOfDay) * 60
    let endSec = Int64(qh.endMinuteOfDay) * 60

    if startSec > endSec {
        if secOfDay >= startSec {
            let targetLocal = (localDay + 1) * 86_400 + endSec
            return (targetLocal - localUtcOffsetSec, true)
        } else if secOfDay < endSec {
            let targetLocal = localDay * 86_400 + endSec
            return (targetLocal - localUtcOffsetSec, true)
        }
        return (desiredFireUnix, false)
    } else {
        if secOfDay >= startSec && secOfDay < endSec {
            let targetLocal = localDay * 86_400 + endSec
            return (targetLocal - localUtcOffsetSec, true)
        }
        return (desiredFireUnix, false)
    }
}
```

All arithmetic is integer `Int64` in seconds. Splitting `startSec > endSec` (overnight) from `startSec < endSec` (same-day) handles both `22:00..08:00` and `01:00..06:00` without special-casing midnight.

## Pitfalls

1. **Checking daily caps before shifting quiet hours.** A reminder requested at 23:30 fires at 08:00 the next morning. If you count it against today's cap before shifting, you can accidentally deliver 3 alerts tomorrow morning. Always shift first, then bucket by the shifted local day.
2. **Evaluating caps in chronological order instead of priority order.** If a low-priority tip at 09:00 grabs the only daily slot, a high-priority guild raid alert at 19:00 gets dropped. Sort by priority descending during cap admission, then sort chronologically for output.
3. **Ignoring negative UTC offsets with `%` modulo.** In Swift, `(-100) % 86_400 == -100`, not `86_300`. Using `localSec - floorDiv(localSec, 86_400) * 86_400` guarantees `secOfDay` is strictly non-negative.
4. **Letting opted-out categories consume daily or weekly cap slots.** Opt-out filtering must run before cap accounting; otherwise a high-priority marketing blast the user disabled would silently block their daily-reward reminder.
5. **Forgetting to cancel stale comeback alerts on app open.** Showing a "We miss you!" banner five minutes after the player already launched the game erodes trust. Always pass scheduled alerts through `cancelPendingOnAppReturn` on foreground.

## How we test it

Compile and run with:

```bash
swiftc -O -swift-version 5 NotificationPlanner.swift main.swift -o /tmp/t_notif_planner && /tmp/t_notif_planner && rm -f /tmp/t_notif_planner
```

`main.swift` runs 12 checks covering: daytime passthrough, 23:30 shifting to 08:00 next morning, 02:15 shifting to 08:00 same morning, daily cap dropping the lowest-priority candidate, 7-day rolling weekly cap opening on day 7, same-category deduplication keeping highest priority and earliest tie-breaker, opted-out category exclusion without cap consumption, high-priority preemption of earlier low-priority candidates, disabled quiet hours passthrough, negative UTC-8 midnight wrap-around, app-return cancellation, and order-independent determinism.

Expected last line: `all checks PASS (12)`.

## Try this

1. Add a minimum spacing rule (for example, 3 hours between any two accepted notifications) inside the cap-admission loop so two quiet-hours-shifted alerts do not both fire at `08:00:00` simultaneously.
2. Pass a non-empty `recentDeliveredUnix` history into `plan(...)` and verify that already-delivered notifications today reduce the remaining daily and weekly budget.
3. Flip `quietHours` to a same-day window (`01:00` to `06:00`) and write a check confirming `00:45` passes unchanged while `01:30` shifts to `06:00`.
