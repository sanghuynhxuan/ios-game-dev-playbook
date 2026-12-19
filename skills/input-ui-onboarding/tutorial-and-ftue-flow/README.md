# Tutorial and FTUE flow

## What it is

A directed First-Time User Experience (FTUE) step-graph controller (`TutorialFlow.swift`) that manages linear and branching onboarding flows with prerequisites, multi-part trigger counts, optional vs mandatory steps, JSON checkpoint persistence with safe rewind boundaries, skip-optional and skip-all controls, an inactivity stall timer that emits progressive hints, and a static graph validator catching cycles, missing prerequisites, and unreachable orphan steps.

## When to use / when not

Use it for mobile and cross-platform game onboarding where players can background or force-quit the app mid-tutorial, where branching steps (like "collect 3 coins" and "try dodging") converge on a crafting or combat milestone, and where QA needs compile-time or CI validation that designers did not leave circular or unreachable tutorial nodes. Do not use it for general RPG quest logs with complex inventory predicates and branching dialogue trees (use a full quest/dialogue graph engine instead).

## How it works

1. **Prerequisite-gated DAG:** Each `TutorialStep` declares `id`, `prerequisites`, `triggerEvent`, `requiredCount`, `isOptional`, `isCheckpoint`, and progressive `hints`. A step unlocks when every prerequisite is either in `completedSteps` or `skippedSteps`. Multiple parallel branches can be active simultaneously while downstream join steps (such as `craft_open`, requiring both `collect_coins` and `dodge_tip`) remain strictly locked until all prerequisites finish.
2. **Safe checkpoint persistence and rewind:** Runtime completion is tracked in `completedSteps`, while durable state is stored in `persistedCompletedSteps` and serialized via `Codable` (`FTUECheckpoint`).
   - Multi-part counts (`progressCounts`, e.g., `2 / 3` coins) stay ephemeral until the step finishes.
   - Non-checkpoint intermediate steps (`isCheckpoint == false`, such as opening a crafting modal before confirming the craft) advance in memory without flushing to disk. When the terminating checkpoint step (`craft_confirm`, `isCheckpoint == true`) completes, `flushCheckpoint(through:)` persists that step and all completed prerequisite ancestors atomically.
   - If the player kills the app at `2 / 3` coins or right after opening the crafting modal, reloading `exportCheckpointJSON()` cleanly rewinds to the last safe checkpoint (`collect_coins` at `0 / 3`, or `craft_open`) so the player is never soft-locked on a missing UI modal.
3. **Skip controls:** `skipOptional()` skips the primary active step only when `isOptional == true` (returning `false` on mandatory steps) and unblocks downstream join steps. `skipAll()` marks `skippedAll = true`, clears pending progress, and persists across app restarts.
4. **Inactivity stall timer:** Calling `step(dt:)` accumulates `stallElapsed` while the player stays on `primaryActiveStep`. Reaching `hintIntervalSec` (`5.0` to `6.0 s`) emits `hints[nextHintIndex]`, increments `nextHintIndex`, and resets `stallElapsed` until all hints are exhausted. Any matching progress event or `recordPlayerActivity()` resets `stallElapsed` to `0`, preventing hints from firing during active play.
5. **Static graph validation:** `TutorialFlowController.validate(steps:entryStepIDs:)` runs duplicate-ID checks, missing-prerequisite checks, a 3-color DFS cycle detector, and Kahn's topological reachability pass from allowed entry roots to flag cycles and orphaned steps before shipping.

Tuning table and measured numbers (benchmark on Apple Silicon laptop class):

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| `hintIntervalSec` | `5.0` to `6.0 s` | GUESS | Long enough for exploration, short enough to stop drop-off |
| Progressive hints per step | `1` to `3` strings | GUESS | Escalate from subtle prompt to explicit highlight |
| `isCheckpoint` boundaries | End of atomic UI/gameplay sequences | GUESS | Never checkpoint mid-modal or mid-cutscene |
| App-kill rewind on `2 / 3` coins | Resumes at `collect_coins`, progress `0` | MEASURED | Verified via JSON round-trip reload |
| App-kill rewind on `craft_open` (`isCheckpoint = false`) | Resumes at `craft_open` | MEASURED | Prevents soft-lock when craft modal closes on restart |
| Stall hint emission (`hintIntervalSec = 5.0 s`) | Fires hint `0` at `5.5 s`, hint `1` at `+5.0 s`, then stops | MEASURED | Resets cleanly on matching trigger event |
| Full 5-step FTUE flow throughput | `145.33K flows/s` (`344.04 ms` / 50k flows) | MEASURED | Apple Silicon laptop class, `-O` build |

## Code walk-through

Event progression, safe checkpoint flushing, and stall-hint timing in `TutorialFlow.swift`:

```swift
@discardableResult
public func handleEvent(_ event: FTUEEvent) -> FTUEUpdateOutput {
    guard !skippedAll else { return .empty(isComplete: true) }

    let active = unlockedSteps
    var progressed: [StepID] = []
    var newlyCompleted: [StepID] = []
    var checkpointUpdated = false

    for step in active where step.triggerEvent == event {
        let nextCount = progressCounts[step.id, default: 0] + 1
        progressCounts[step.id] = nextCount
        progressed.append(step.id)

        if nextCount >= step.requiredCount {
            completedSteps.insert(step.id)
            progressCounts.removeValue(forKey: step.id)
            newlyCompleted.append(step.id)

            if step.isCheckpoint {
                flushCheckpoint(through: step.id)
                checkpointUpdated = true
            }
        }
    }

    if !progressed.isEmpty {
        stallElapsed = 0.0
        syncTrackedHintStep()
    }
    return FTUEUpdateOutput(
        progressedSteps: progressed,
        completedSteps: newlyCompleted,
        emittedHint: nil,
        checkpointUpdated: checkpointUpdated,
        isFlowComplete: isComplete
    )
}
```

- Iterating `unlockedSteps` (filtered in definition order) ensures locked future events can never accidentally complete early even if the player performs an advanced action ahead of schedule.
- `flushCheckpoint(through:)` walks prerequisite ancestors on disk-write boundaries so intermediate `isCheckpoint == false` steps are committed atomically alongside their closing checkpoint.
- `exportCheckpointJSON()` encodes with `.sortedKeys`, guaranteeing deterministic byte-identical save files across runs and platforms.

## Pitfalls

1. **Persisting every single tap as a checkpoint.** Saving completion right after `"opened_craft_menu"` means killing the app before tapping `"Craft"` reloads into `"tap Craft button"` while the crafting menu is closed, soft-locking the player. Only set `isCheckpoint = true` at safe world or hub states.
2. **Shipping unvalidated JSON tutorial graphs.** A single typo in a prerequisite string (`"collect_coin"` instead of `"collect_coins"`) or an accidental cycle permanently traps every new player. Run `TutorialFlowController.validate` in unit tests on every build.
3. **Spamming stall hints every frame once the timer expires.** Failing to reset `stallElapsed` or advance `nextHintIndex` floods the UI and voice-over queue at 60 Hz after 5 seconds. Advance the index and cap after `hints.count`.
4. **Blocking mandatory progression on a skipped optional branch.** If `craft_open` lists an optional `dodge_tip` as a prerequisite, checking only `completedSteps` instead of `completedSteps union skippedSteps` locks players out whenever they click Skip. Treat both completed and skipped IDs as satisfied prerequisites.
5. **Replaying completed tutorials after an app update adds new steps.** Always intersect loaded checkpoint IDs with current valid step IDs and keep stable string `StepID`s rather than numeric array indices so adding or reordering steps never corrupts returning players' saves.

## How we test it

Compile and run the 12 deterministic checks in `main.swift`:

```bash
swiftc -O -swift-version 5 TutorialFlow.swift main.swift -o /tmp/t_ftue && /tmp/t_ftue && rm -f /tmp/t_ftue
```

The checks verify clean validation of a 5-step branching DAG, linear progression on matching events, rejection of wrong or locked events, multi-branch join gating, JSON checkpoint save/reload mid-flow, safe rewind when killed mid-multi-part (`2/3` coins) or before a checkpoint boundary (`craft_open`), `skipOptional` refusing mandatory steps while advancing optional ones, `skipAll` persistence across reload, progressive stall hint emission and capping, stall timer reset on player progress, cycle + missing-prerequisite + orphan-step static detection, and deterministic replay.

## Try this

1. Add a 3-node cycle (`x -> y -> z -> x`) to a test graph and inspect the exact `nodes` reported by `TutorialFlowController.validate`.
2. Change `craft_open.isCheckpoint` from `false` to `true` and re-run check 6 to observe how persisting an intermediate modal step prevents safe rewind on app restart.
3. Add a `stepTimeoutSkipSec` option for optional steps so players who ignore an optional tip for `20 s` automatically auto-skip it instead of getting nagged repeatedly.
