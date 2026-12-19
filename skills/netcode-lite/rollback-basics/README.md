# Rollback Basics

![GGPO-Style Rollback Timeline and Input-Delay Tradeoff](media/rollback.png)

## What it is

A dependency-free Swift GGPO-style rollback netcode core for deterministic 2-player action and fighting games. It combines a fixed-size circular `StateSnapshotRing` (`maxRollbackFrames = 8`), a per-frame local and remote `InputHistoryRing` that predicts missing remote inputs by repeating the last confirmed remote input, configurable local `inputDelay` (`0..3` frames), a misprediction detector that compares arriving remote inputs against what was actually simulated, a single-tick rollback executor that restores `StateSnapshot[mispredictFrame]` and re-simulates forward to `currentFrame`, and a 2-peer sweep harness measuring rollback CPU work and peak visual snap distance across `inputDelay = 0, 1, 2, 3` at `80 ms` and `140 ms` RTT.

## When to use / when not

**Use it when:**
- Building 2-player (or small 4-player) fighting games, platform fighters, sports arcade games, or twin-stick duels where crisp zero-to-two-frame local responsiveness is mandatory.
- Your simulation state is compact (a few hundred bytes to a few kilobytes), completely deterministic (integer/fixed-point math), and fast enough to step 8 times inside a single `16.6 ms` frame budget.
- You want peers to stay bit-for-bit synchronized without waiting for every remote input packet like pure delay-based lockstep.

**Do not use it when:**
- Your match has 16+ players over an authoritative server (N-way peer-to-peer input mesh and heavy full-world re-simulation do not scale; use client prediction + snapshot interpolation instead).
- Your simulation depends on non-deterministic third-party physics or large unserializable scene graphs that cannot be snapshotted and restored cleanly in microseconds.
- Audio, particle, and animation systems are tightly coupled to simulation `step()` calls without idempotent playback triggers (re-simulating 5 frames would double-trigger hit sparks and SFX!).

## How it works

### 1. Predict forward and save circular state snapshots

Every `60 Hz` tick, `RollbackSession.advanceFrame(localRawInput:)`:
1. Verifies `(currentFrame - (confirmedFrame + 1)) < maxRollbackFrames`. If the remote peer lags past `maxRollbackFrames` (`8` frames = `133 ms`), `advanceFrame` returns `nil` and increments `stallCount` instead of corrupting the ring buffer.
2. Stores `localRawInput` at `targetFrame = currentFrame + inputDelay` (frames `0 ..< inputDelay` are pre-seeded neutral).
3. Saves `currentState` into `StateSnapshotRing` at `slot = currentFrame % (maxRollbackFrames + 1)` BEFORE stepping.
4. Uses `confirmedRemoteInput[currentFrame]` if it has already arrived, otherwise predicts by repeating `lastConfirmedRemoteInput`, records `usedRemoteInput[currentFrame]`, and advances `currentState` by one deterministic step.

### 2. Misprediction detection, rewind, and single-tick replay

When a remote input packet arrives in `receiveRemoteInput(frame:input:)`:
1. Duplicates and already-confirmed frames (`frame <= confirmedFrame`) are ignored idempotently; future frames (`frame >= currentFrame`) are buffered with zero rollback.
2. Otherwise, the session scans unconfirmed simulated frames `(confirmedFrame + 1) ..< currentFrame` to find the earliest frame `rewindFrame` whose expected remote input differs from `usedRemoteInput[f]`.
3. If prediction matched (for example, holding a constant direction), rollback depth is `0`.
4. If prediction differed, the session loads `stateRing.load(frame: rewindFrame)` and re-simulates every frame `f` from `rewindFrame` up to `currentFrame - 1` in one tick, refreshing `stateRing` and `usedRemoteInput[f]` along the way, then advances `confirmedFrame` contiguously.

### 3. Input-delay vs rollback tradeoff sweep (240 frames)

Adding 1 to 3 frames of local `inputDelay` gives remote packets extra transit time to arrive before their frame executes, shrinking rollback depth, re-sim CPU work, and peak opponent visual snap distance while keeping Peer 0, Peer 1, and offline ground truth 100% bit-identical:

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| Max rollback window (`maxRollbackFrames`) | `8` frames (`133 ms` at `60 Hz`) | GUESS | Standard fighting-game rollback cap before graceful stall |
| State ring buffer capacity | `maxRollbackFrames + 1` (`9` slots) | GUESS | Wraps cleanly past 320+ frames without overwriting unconfirmed slots |
| Local `inputDelay` sweep range | `0, 1, 2, 3` frames (`0..50 ms`) | GUESS | Trades local input latency against rollback depth and visual snaps |
| `80 ms` RTT: `delay=0` vs `delay=1` | `174` (`1.512 u`) vs `115` (`1.070 u`) | MEASURED | Re-sim frames & max visual snap over 240 frames (`maxDepth 3 -> 2`) |
| `80 ms` RTT: `delay=2` vs `delay=3` | `57` (`0.566 u`) vs `0` (`0.000 u`) | MEASURED | At `delay=3` (`50 ms >= 40 ms` one-way), rollbacks drop to zero |
| `140 ms` RTT: `delay=0` vs `delay=1` | `288` (`2.207 u`) vs `229` (`1.891 u`) | MEASURED | `maxDepth 5 -> 4`, bit-exact checksum parity with ground truth |
| `140 ms` RTT: `delay=2` vs `delay=3` | `171` (`1.512 u`) vs `114` (`1.070 u`) | MEASURED | `maxDepth 3 -> 2`, cuts re-sim work by `60.4%` vs `delay=0` |
| Single re-simulated frame cost | `14.9 ns/frame` (`0.12 us` for 8f) | MEASURED | 50k steps, Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The misprediction scan and single-tick rollback executor in `RollbackNetcode.swift`:

```swift
let scanStart = max(0, confirmedFrame + 1)
var earliestMispredict: Int? = nil
var runningPred = confirmedFrame >= 0
    ? (inputHistory.confirmedRemoteInput(for: confirmedFrame) ?? lastConfirmedRemoteInput)
    : .neutral

for f in scanStart..<currentFrame {
    if let c = inputHistory.confirmedRemoteInput(for: f) {
        runningPred = c
    }
    if runningPred != inputHistory.usedRemoteInput(for: f) {
        earliestMispredict = f
        break
    }
}

if let rewindFrame = earliestMispredict, var restored = stateRing.load(frame: rewindFrame) {
    let preRemoteX = remoteFighterPos(currentState)
    var pred = rewindFrame > 0
        ? (inputHistory.confirmedRemoteInput(for: rewindFrame - 1) ?? expectedRemoteInput(for: rewindFrame - 1, fallback: .neutral))
        : .neutral

    for f in rewindFrame..<currentFrame {
        stateRing.save(frame: f, state: restored)
        if let c = inputHistory.confirmedRemoteInput(for: f) { pred = c }
        inputHistory.setUsedRemote(frame: f, input: pred)
        let lIn = inputHistory.localInput(for: f)
        restored = stepWith(restored, local: lIn, remote: pred)
    }
    currentState = restored
    let snapDist = abs(remoteFighterPos(currentState) - preRemoteX)
    ...
}
```

- Re-saving `stateRing.save(frame: f, state: restored)` during replay is critical: if another misprediction arrives on a subsequent tick for `f + 1`, its pre-step snapshot must reflect the corrected timeline, not the stale predicted timeline.
- Updating `pred` whenever `confirmedRemoteInput(for: f)` exists ensures that still-unconfirmed frames after `rewindFrame` automatically adopt the newest confirmed remote input as their updated prediction.

## Pitfalls

- **Forgetting to re-save snapshots during rollback replay:** If you restore `state[10]` and re-simulate frames `10..14` without overwriting `state[11..14]`, a second misprediction at frame `12` loads the old pre-rollback snapshot and causes permanent desync.
- **Triggering audio/VFX directly inside `stepGameState`:** Replaying 5 frames fires attack sound effects and hit-stop particles multiple times on every misprediction. Emit presentation events keyed by `(frame, eventID)` or render strictly from the final post-rollback state at the end of the tick.
- **Using floating-point physics or unsorted containers in `GameState`:** Rollback relies on deterministic replay; any 1-ULP drift between peers makes restored states diverge permanently. Use fixed-point integer coordinates (`Int64`) and deterministic FNV-1a checksums to verify sync.
- **Allowing `currentFrame` to advance past `confirmedFrame + maxRollbackFrames`:** Stepping past the ring capacity overwrites the oldest unconfirmed snapshot, making recovery impossible when a lagging peer's packet finally arrives. Stall gracefully until `confirmedFrame` advances.
- **Ignoring out-of-order UDP packet arrival:** On mobile networks, frame `12` can arrive before frame `11`. Only advance `confirmedFrame` contiguously when every frame up to `confirmedFrame + 1` has been confirmed, while still storing out-of-order frames in `InputHistoryRing`.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 RollbackNetcode.swift main.swift -o /tmp/t_rollback && /tmp/t_rollback && rm -f /tmp/t_rollback
```

To regenerate the timeline and sweep chart from `--dump`:

```bash
python3 -B render.py
```

`main.swift` runs 12 distinct `check(...)` assertions verifying: zero rollbacks and exact ground-truth parity at zero latency, zero extra rollbacks when late inputs match predicted held input, exact `N=5` frame rollback and bit-identical convergence on a mispredicted input, multi-misprediction convergence at `120 ms` RTT, full 240-frame convergence at `80 ms` and `140 ms` RTT, monotonic reduction of rollback count, re-sim frames, and visual snap error as `inputDelay` sweeps `0 -> 3` at `80 ms` and `140 ms` RTT, graceful stalling at `maxRollbackFrames = 8` with exact post-stall convergence, clean ring-buffer wrap across 320 frames, idempotent handling of out-of-order and duplicate packets, and seeded determinism with per-frame re-sim throughput.

## Try this

1. **Test asymmetric input delay:** Give Peer 0 `inputDelay = 0` and Peer 1 `inputDelay = 2` in a custom test harness, adapt the ground-truth schedule per player, and observe how Peer 1 sees far fewer rollbacks than Peer 0 at `100 ms` RTT.
2. **Add packet loss with redundant input bundling:** Drop `10%` of remote packets in `runTwoPeerMatch`, bundle the last `4` local inputs inside every UDP datagram, and confirm that both peers still converge bit-for-bit with zero stalls.
3. **Add a 1-frame visual hit-confirm grace delay:** Suppress playing hit-confirm audio/flash until `frame <= confirmedFrame` (or wait 2 frames) and measure how many false hit-flash rollbacks vanish at `140 ms` RTT (`delay = 1`).
