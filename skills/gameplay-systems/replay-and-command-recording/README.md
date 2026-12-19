# replay-and-command-recording

## What it is

A deterministic game replay and command-recording system in pure Swift. It compresses per-tick input bitmasks with Run-Length Encoding (RLE), stores periodic full-state keyframes for bounded O(1) forward and backward scrubbing, serializes to both compact binary (`RPL1`) and JSON formats, and verifies replay integrity via FNV-1a world-state hashes on every keyframe and final tick to pinpoint desyncs immediately.

## When to use / when not

Use it in platformers, fighting games, RTS/tactics games, racing ghosts, and roguelikes for instant kill-cams, bug-report reproduction files, leaderboards, and automated regression tests. Storing compact inputs instead of per-frame world dumps keeps 10-second clips under half a kilobyte.

Do not use it if your simulation depends on non-deterministic third-party physics (such as unseeded float ragdolls across different CPU architectures) without first locking down a fixed-point or deterministic simulation layer.

## How it works

1. **Integer-deterministic simulation (`SimWorld`)**: positions and velocities live in millimeters (`Int32`) and randomness advances an explicit `rngState: UInt64` stored inside `SimState`. Because zero hidden global state or platform-dependent float rounding enters `step`, replaying identical inputs reproduces identical bits.
2. **RLE input stream (`RLEInputRun`)**: human and AI inputs stay constant for dozens of frames at a time. Each run stores `(mask: UInt16, count: UInt16)` in 4 bytes, splitting cleanly if a hold exceeds `65,535` ticks. A 600-tick (10 s @ 60 Hz) platformer trace collapses from `1,200 B` raw to `96 B` (`24` runs, **12.50x** compression).
3. **Periodic keyframes for bounded seeking**: every `keyframeInterval` ticks (default `120`, i.e. 2 seconds at 60 Hz), `ReplayRecorder` appends a `ReplayKeyframe(tick, state, stateHash)`. Seeking to any tick `T` (forward OR backward) loads the nearest keyframe with `kf.tick <= T`, looks up inputs in `O(log R)` via binary search over run start ticks, and steps at most `keyframeInterval - 1` ticks.
4. **Compact binary encoding and desync verification**: `encodeBinary()` packs magic `"RPL1"`, `simVersion`, header, `initialState`, RLE runs, and keyframes in little-endian layout (`445 B` total for 600 ticks + 6 keyframes). `verifyIntegrity()` checks `simVersion`, replays every tick, and compares every keyframe's FNV-1a hash plus `finalStateHash`, flagging the exact keyframe tick where corrupted input or physics drift first occurred.

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| Keyframe interval | `120 ticks` (`2.0 s` @ 60 Hz) | GUESS | Bounds worst-case scrub latency to 119 sim steps |
| Fixed-point position scale | `1 mm` (`Int32`) | GUESS | Avoids cross-CPU float rounding drift |
| 600-tick input compression (`raw` vs `RLE`) | `1,200 B` -> `96 B` (`24 runs`, `12.50x`) | MEASURED | Realistic held-input platformer trace |
| Full binary payload (`600 ticks` + `6 keyframes`) | `445 bytes` | MEASURED | Round-trips identically via `encodeBinary` / `decodeBinary` |
| Forward seek `0 -> 350` / backward seek `500 -> 150` | `110` ticks / `30` ticks simulated | MEASURED | Bit-identical to full tick-0 replay |
| 2000 random seeks across 600 ticks (Apple Silicon laptop class) | `2215.9 us` (`1.11 us/seek`) | MEASURED | Instant UI timeline scrubbing, `-O` build |

## Code walk-through

```swift
@discardableResult
public mutating func seek(to targetTick: UInt32) -> UInt32 {
    let clamped = min(recording.initialState.tick + recording.totalTicks, max(recording.initialState.tick, targetTick))

    var bestState = recording.initialState
    for kf in recording.keyframes where kf.tick <= clamped {
        bestState = kf.state
    }

    currentState = bestState
    var simulated: UInt32 = 0
    while currentState.tick < clamped {
        let mask = input(atTick: currentState.tick)
        SimWorld.step(&currentState, input: mask, config: config)
        simulated += 1
    }
    return simulated
}
```

Because `seek` always restores an authoritative keyframe `<= targetTick` and rolls forward with the exact same `SimWorld.step` function, scrubbing backward from tick 500 to tick 150 needs no inverse-physics math and stays bit-identical to linear playback.

## Pitfalls

1. **Forgetting to include RNG state in `SimState` and keyframes.** If a seek reloads position and velocity from tick 240 but leaves the PRNG at tick 500, every subsequent random roll diverges immediately. Keep `rngState` inside `SimState` and hash it.
2. **Omitting a simulation version number from the replay header.** Tweaking jump velocity or gravity in a patch invalidates old replays; without `simVersion`, players watch broken ghosts walk into walls instead of seeing a clean version-mismatch notice.
3. **Hashing only at the final tick.** When a 10-minute replay desyncs, knowing only the final hash gives no clue where it diverged. Hashing every keyframe narrows any desync to a single 2-second window immediately.
4. **Assuming every physics tweak triggers desync at every tick.** A small gravity tweak during a short jump can get absorbed when the player lands on `y = 0` before the next keyframe; test desync detection across continuous state variables (position, score, RNG) as well as impulse events.
5. **Unchecked binary decoding on untrusted replay files.** Reading lengths directly from user-submitted leaderboard files without bounds checks crashes the app. Validate magic bytes and remaining byte counts before every field read.

## How we test it

Compile and run with:

```sh
swiftc -O -swift-version 5 ReplaySystem.swift main.swift -o /tmp/t_replay && /tmp/t_replay && rm -f /tmp/t_replay
```

The 11 checks in `main.swift` verify: 600-tick record-and-replay bit-identical hash match, >5x RLE compression (`12.50x` measured), compact binary round-trip (`445 B`), JSON round-trip, direct forward seek to tick 350 matching full replay in exact 110 simulated ticks, backward seek `500 -> 150` matching full replay in exact 30 simulated ticks, corrupted input flagging exact desync at keyframe 240, 1 mm/tick^2 acceleration drift flagging desync at keyframe 120 alongside `simVersion` mismatch detection, safe handling of empty 0-tick replays, rejection of truncated/bad-magic binary blobs, and cross-run determinism.

## Try this

1. Lower `keyframeInterval` from `120` to `30` ticks and compare the binary payload size (`445 B`) against the 2000-seek benchmark latency to map the memory-vs-scrub-speed tradeoff.
2. Add a `diffReport` helper that binary-searches between the last valid keyframe and the first desynced keyframe to pinpoint the exact single tick where a physics change first diverged.
3. Extend `RLEInputRun` to record a second player's `UInt16` bitmask (or a signed `Int8` analog stick axis) and measure how RLE compression changes on noisy analog input vs quantized 8-way input.
