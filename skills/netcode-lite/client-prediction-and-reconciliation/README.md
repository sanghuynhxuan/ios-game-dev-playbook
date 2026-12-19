# Client Prediction and Reconciliation

![Client-Side Prediction and Reconciliation](media/prediction.png)

## What it is

A standalone Swift authoritative-server and client-side prediction simulator running over a deterministic simulated UDP channel with configurable one-way latency, jitter, and packet loss. The client stamps every input command with a monotonic sequence number `seq`, predicts movement locally with zero wait, keeps unacknowledged inputs in a bounded ring buffer, and reconciles every arriving authoritative server snapshot (`lastProcessedSeq`) by resetting to server truth, dropping acknowledged inputs, replaying the remaining unacknowledged inputs in order, and exponentially smoothing any residual visual offset so corrections never teleport-pop.

## When to use / when not

**Use it when:**
- Building responsive first-person, third-person, or top-down action multiplayer games over an authoritative server where waiting 100 to 200 ms for a server round trip before moving feels unplayable.
- You want cheat-resistant server authority (server validates movement, collisions, and knockback impulses) without sacrificing crisp local controls.
- You need deterministic convergence under real mobile Wi-Fi/LTE conditions (120 ms RTT, 15 ms jitter, and 15% packet loss).

**Do not use it when:**
- You are building a 2-player fighting game or small RTS where peer-to-peer rollback or lockstep gives lower latency without server hosting costs.
- The predicted entity is controlled by another remote player whose future inputs you do not know (use snapshot interpolation with bounded dead-reckoning for remote entities instead).
- Server physics depend heavily on complex unpredicted multi-body interactions where every frame diverges from client prediction; keep predicted movement decoupled from unpredicted dynamic physics clutter.

## How it works

### 1. Client prediction with sequence-tagged input ring buffer

At `60 Hz` (`dt = 1/60 s`), the client calls `sampleAndPredict(moveInput:dt:)`:
1. Assigns a monotonic sequence number `seq` and appends `InputCmd(seq, moveInput, dt)` into `InputRingBuffer` (hard-capped at `128` entries).
2. Immediately runs `stepPlayerPhysics` locally so the player moves on the very frame they press a button. Under `120 ms` RTT (`60 ms` one-way), the client smoothly leads the server's authoritative position by `0.533` units at `8.0 u/s` top speed (`~4` ticks of one-way transit).
3. Transmits `InputCmd` over the simulated channel to the server.

### 2. Authoritative server step and snapshot broadcast

On each server tick, `AuthoritativeServer.step(arrivedInputs:now:)` sorts arrived commands by ascending `seq`, discards any stale or duplicate command with `seq <= lastProcessedSeq`, steps the exact same `stepPlayerPhysics` function, applies any server-only authoritative event (such as a knockback bump at `t = 1.0 s`), and emits `ServerSnapshot(serverTick, lastProcessedSeq, state, serverTime)`.

### 3. Reconciliation and exponential visual smoothing

When a snapshot arrives on the client:
1. **Stale rejection:** Ignore the snapshot if `lastProcessedSeq < lastAckedSeq`, or if `lastProcessedSeq == lastAckedSeq` and `serverTick <= lastServerTick`.
2. **Buffer trim and replay:** Drop all buffered commands with `seq <= lastProcessedSeq`, reset `predictedState = snapshot.state`, and replay every remaining unacknowledged command in order through `stepPlayerPhysics`.
3. **Zero-pop visual smoothing:** Record `oldRenderedPos` before snapping `predictedState`, then set `visualOffset = oldRenderedPos - predictedState.pos` (snapping directly only if `|offset| > hardSnapThreshold = 6.0` units). On each tick, `visualOffset` decays exponentially by `exp(-smoothRate * dt)` (`smoothRate = 14.0 1/s`, half-life `~50 ms`).

When client and server physics match cleanly under `120 ms` RTT, measured reconciliation error is `0.00e+00`. When the server injects an unpredicted knockback bump (`deltaPos = -1.4`, `deltaVel = -12.0` at `t = 1.0 s`), the raw authoritative correction is `2.580` units, while exponential smoothing limits the worst single-frame visual step to `0.499` units (a `5.2x` pop reduction) and still converges to `0.00e+00` final error. Under `120 ms` RTT + `15%` packet loss + `15 ms` jitter (`35` client-to-server drops, `28` server-to-client drops), peak reconciliation correction is `0.400` units and both authoritative and visual positions converge to `0.00e+00` once inputs stop.

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| Fixed simulation tick `dt` | `1 / 60 s` (`60 Hz`) | GUESS | Shared identically by client prediction and server authority |
| Movement `maxSpeed` / `accel` / `decel` | `8.0` / `42.0` / `36.0` | GUESS | Starting arcade locomotion profile (units/s and units/s^2) |
| Visual error `smoothRate` | `14.0 1/s` (~`50 ms` half-life) | GUESS | Fast enough to feel accurate, soft enough to hide small drops |
| Hard snap threshold | `6.0` units | GUESS | Teleports immediately on huge warps (e.g. respawn/portal) |
| Input ring buffer capacity | `128` cmds (`2.13 s` at `60 Hz`) | GUESS | Bounds memory even during total disconnect |
| Clean `120 ms` RTT max recon error | `0.00e+00` units | MEASURED | Steady lead `0.533` units at `8.0 u/s` |
| Knockback raw snap vs smoothed step | `2.580` vs `0.499` units | MEASURED | `5.2x` reduction in single-frame pop, `0.00e+00` final error |
| `120 ms` RTT + `15%` loss + `15 ms` jitter | `0.400` max recon, `0.00e+00` final drift | MEASURED | `35` C2S drops + `28` S2C drops; max unacked ring = `14` over 600 ticks |
| Reconciliation throughput (8-cmd replay) | `58.5 ns/reconcile` | MEASURED | 20k iterations, Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The reconciliation and exponential visual smoothing core in `ClientPrediction.swift`:

```swift
@discardableResult
public mutating func reconcile(snapshot: ServerSnapshot) -> Double? {
    if snapshot.lastProcessedSeq < lastAckedSeq {
        staleSnapshotsIgnored += 1
        return nil
    }
    if snapshot.lastProcessedSeq == lastAckedSeq && snapshot.serverTick <= lastServerTick {
        staleSnapshotsIgnored += 1
        return nil
    }

    let oldPredictedPos = predictedState.pos
    let oldRenderedPos = renderedPos

    lastAckedSeq = snapshot.lastProcessedSeq
    lastServerTick = snapshot.serverTick
    unackedInputs.dropUpTo(seq: snapshot.lastProcessedSeq)

    // Reset to server authoritative state and replay all remaining unacked inputs in order.
    var replayed = snapshot.state
    for cmd in unackedInputs.items {
        replayed = stepPlayerPhysics(replayed, moveInput: cmd.moveInput, dt: cmd.dt, params: params)
    }
    predictedState = replayed
    reconcileCount += 1

    let rawCorrection = abs(predictedState.pos - oldPredictedPos)
    let newOffset = oldRenderedPos - predictedState.pos
    visualOffset = abs(newOffset) > hardSnapThreshold ? 0.0 : newOffset
    return rawCorrection
}
```

- Capturing `oldRenderedPos` before snapping `predictedState` guarantees zero discontinuity on the exact reconciliation frame; the camera or mesh glides smoothly into place over subsequent frames via `visualOffset *= exp(-smoothRate * dt)`.
- Checking both `lastProcessedSeq` and `serverTick` rejects stale out-of-order UDP snapshots while still honoring server-only impulses (knockback, stun, moving platforms) that arrive when the player is idle and `lastProcessedSeq` has not changed.

## Pitfalls

- **Divergent client and server physics constants or `dt`:** Even a `1%` mismatch in `accel`, `maxSpeed`, or variable frame-time `dt` causes continuous micro-reconciliations every single snapshot, producing permanent jitter. Share one pure `stepPlayerPhysics` function and fixed `dt` on both sides.
- **Replaying `predictedState` without dropping `seq <= lastProcessedSeq`:** Re-applying inputs the server already processed double-counts movement and shoots the player forward on every packet. Always trim `cmd.seq <= snapshot.lastProcessedSeq` before replaying.
- **Ignoring `serverTick` when guarding against stale snapshots:** Checking only `snapshot.lastProcessedSeq <= lastAckedSeq` drops legitimate server updates whenever the player stops moving or experiences a knockback while no new client inputs have arrived.
- **Smoothing `predictedState` instead of a separate `visualOffset`:** Blending the authoritative physics state itself corrupts future input replays and feeds error back into reconciliation. Keep `predictedState` exact and isolate smoothing strictly in `visualOffset` for rendering.
- **Unbounded unacked input queues on disconnect:** If the client loses connectivity for 30 seconds without a ring-buffer cap, the unacked queue grows linearly and triggers a massive replay hitch if a late packet arrives. Always enforce a fixed ring capacity.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 ClientPrediction.swift main.swift -o /tmp/t_pred && /tmp/t_pred && rm -f /tmp/t_pred
```

To regenerate the two-panel chart from `--dump`:

```bash
python3 -B render.py
```

`main.swift` runs 12 distinct `check(...)` assertions verifying: zero prediction error at zero latency, smooth ahead-of-server prediction at `120 ms` RTT, near-zero reconciliation error when physics match, accurate replay and convergence after a server-side knockback impulse, monotonic exponential visual smoothing without teleport pop, convergence within `1e-3` under `120 ms` RTT + `15%` packet loss + `15 ms` jitter, rejection of stale out-of-order snapshots, bounded input ring memory across 600 ticks, hard-cap safety during total blackout, stationary server impulse handling, bit-identical replay parity, and seeded determinism with reconciliation throughput.

## Try this

1. **Bundle redundant inputs to beat packet loss:** Modify `SimulatedChannel` sends so every client datagram carries the last `3` `InputCmd`s instead of `1`, re-run `python3 -B render.py`, and compare peak reconciliation error under `15%` packet loss against the single-command baseline (`0.400` units).
2. **Introduce a deliberate `5%` client speed mismatch:** Multiply `maxSpeed` by `1.05` on the client only and observe how `rawReconError` fires on every snapshot while moving even with `0%` packet loss.
3. **Tune `smoothRate` for fast vs gentle corrections:** Change `smoothRate` in `PredictedClient` from `14.0` to `5.0` and `30.0`, re-run the knockback check, and compare `maxSingleFrameVisualStep` against settling time.
