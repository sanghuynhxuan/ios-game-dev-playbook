# Snapshot Interpolation

![Snapshot Interpolation and Bounded Dead-Reckoning](media/interpolation.png)

## What it is

A dependency-free Swift (`simd`) remote-entity snapshot interpolation and bounded dead-reckoning module. It ingests jittery `20 Hz` server snapshots (`position`, `velocity`, `yaw`, `serverTime`) into a sorted ring buffer, renders remote entities smoothly at `60 Hz` behind real time (`renderTime = estServerTime - interpDelay`), supports both linear and cubic Hermite spline interpolation paired with shortest-arc yaw wrapping across `+/-pi`, degrades gracefully to bounded dead-reckoning extrapolation during packet blackouts (`maxExtrapSec = 0.20 s`), and gently absorbs clock skew and post-drop recovery without visual pops or jitter reversals.

## When to use / when not

**Use it when:**
- Rendering remote players, NPCs, projectiles, or vehicles driven by an authoritative server sending sparse snapshots (`10` to `30 Hz`) over jittery mobile Wi-Fi/LTE links.
- Smooth `60`/`120 Hz` curved motion and clean rotation across the `+/-180 deg` seam matter more than shaving `100 ms` off remote visual latency.
- You need packet drops to stay visually plausible without letting disconnected players fly through walls into infinity.

**Do not use it when:**
- Rendering the locally controlled player (predict local movement immediately and reconcile against the server instead; adding `100 ms` of interpolation delay to your own avatar feels unresponsive).
- Building a 2-player fighting game where every single frame of opponent startup animation must be accurate (use rollback netcode instead).
- Objects teleport frequently without carrying valid velocity vectors (cubic Hermite overshoots across discontinuous warps; flag teleports and reset the buffer on warp events).

## How it works

### 1. Render-time delay and smooth clock-skew tracking

Rendering remote entities at `renderTime = estServerTime - interpDelay` (default `interpDelay = 2 * tickInterval = 0.10 s` for `20 Hz` snapshots) guarantees that two bracketing snapshots `s0.serverTime <= renderTime <= s1.serverTime` are almost always already in the buffer, even when packets arrive with `+/-18 ms` network jitter.

Rather than jumping `estServerTime` to each packet's arrival time, `SnapshotInterpolator` low-pass filters the observed `(serverTime - localTime)` offset (`alpha = 0.15`) and nudges `estServerTime` smoothly at most `+/-5%` per frame (`maxClockSkewRatio = 0.05`). A `+40 ms` clock drift converges to `0.0000 s` residual over 3 seconds with zero clock snaps, while a `500 ms` discontinuity (exceeding `clockSnapThreshold = 0.25 s`) hard-snaps immediately.

### 2. Linear vs cubic Hermite interpolation + shortest-arc yaw

Between bracketing snapshots `s0` and `s1` (`dt = s1.serverTime - s0.serverTime`, `u = (renderTime - s0.serverTime) / dt`):
- **Linear:** `pos = p0 + (p1 - p0) * u`. Cuts corners on curved motion.
- **Cubic Hermite:** Uses both positions and tangent velocities (`m0 = v0 * dt`, `m1 = v1 * dt`):
  `pos = (2u^3 - 3u^2 + 1) p0 + (u^3 - 2u^2 + u) m0 + (-2u^3 + 3u^2) p1 + (u^3 - u^2) m1`.
- **Shortest-arc yaw:** `lerpAngle` wraps `(b - a)` into `(-pi, pi]`, so turning from `+170 deg` to `-170 deg` steps cleanly through `+175 deg`, `180 deg`, and `-175 deg` instead of spinning `340 deg` backwards through `0 deg`.

On a smooth `20 Hz` curved epitrochoid path, measured RMS position error drops from `0.00984` units (linear) to `0.000010` units (cubic Hermite), a `994.7x` accuracy improvement.

### 3. Bounded dead-reckoning and smooth recovery

If packet loss pushes `renderTime` past `newest.serverTime`, `extrapDt = renderTime - newest.serverTime`:
- For `extrapDt <= maxExtrapSec` (`0.20 s`), the buffer extrapolates linearly along `last.vel`.
- Past `maxExtrapSec`, it freezes cleanly at `last.pos + last.vel * maxExtrapSec` with zero velocity (`.clamped`) so a disconnected entity never flies infinitely through level geometry.
- When snapshots resume after a `300 ms` blackout, `SnapshotInterpolator` captures `recoveryOffset = prevRenderedPos - raw.pos` and decays it exponentially (`recoverySmoothRate = 12.0 1/s`), capping the worst single-frame `60 Hz` recovery step at `0.1250` units instead of popping abruptly.

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| Server snapshot rate (`serverTickInterval`) | `20 Hz` (`0.05 s`) | GUESS | Standard bandwidth-friendly mobile server update rate |
| Interpolation delay (`interpDelay`) | `0.10 s` (`2 * tickInterval`) | GUESS | Absorbs 1 dropped packet or `+/-25 ms` jitter before extrapolating |
| Bounded extrapolation cap (`maxExtrapSec`) | `0.20 s` | GUESS | Prevents runaway overshoot during sustained packet drops |
| Max clock skew adjustment (`maxClockSkewRatio`) | `+/-5%` | GUESS | Keeps `renderTime` strictly monotonic without speed-up artifacts |
| Snapshot ring capacity (`maxBufferCount`) | `32` snapshots (`1.6 s`) | GUESS | Evicts oldest snapshots to keep memory constant |
| 20 Hz curved RMS error: Linear vs Hermite | `0.00984` vs `0.000010` u | MEASURED | `994.7x` lower RMS error using snapshot velocities |
| Post-drop recovery max 60 Hz frame step | `0.1250` units | MEASURED | After `350 ms` blackout hitting `.clamped` freeze |
| Clock-skew `+40 ms` residual after `3 s` | `0.0000 s` (`0` hard snaps) | MEASURED | `500 ms` jump triggers immediate hard snap (`1`) |
| Cubic Hermite sample throughput | `57.8 ns/sample` | MEASURED | 100k queries, Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The cubic Hermite spline and bounded extrapolation logic in `SnapshotInterpolation.swift`:

```swift
if renderTime >= last.serverTime - 1e-9 {
    let extrapDt = renderTime - last.serverTime
    if abs(extrapDt) <= 1e-9 {
        return SampledState(pos: last.pos, vel: last.vel, yaw: last.yaw, status: .exact, extrapDuration: 0)
    }
    if extrapDt <= maxExtrapSec {
        return SampledState(
            pos: last.pos + last.vel * extrapDt,
            vel: last.vel,
            yaw: last.yaw,
            status: .extrapolated,
            extrapDuration: extrapDt
        )
    } else {
        return SampledState(
            pos: last.pos + last.vel * maxExtrapSec,
            vel: .zero,
            yaw: last.yaw,
            status: .clamped,
            extrapDuration: maxExtrapSec
        )
    }
}
```

And the Hermite basis evaluation with velocity-scaled tangents:

```swift
let u2 = u * u
let u3 = u2 * u
let h00 = 2.0 * u3 - 3.0 * u2 + 1.0
let h10 = u3 - 2.0 * u2 + u
let h01 = -2.0 * u3 + 3.0 * u2
let h11 = u3 - u2

let m0 = s0.vel * dt
let m1 = s1.vel * dt
let pos = s0.pos * h00 + m0 * h10 + s1.pos * h01 + m1 * h11
```

- Scaling velocities by `dt` (`m0 = s0.vel * dt`) is essential because Hermite basis polynomials are parameterized over `u in [0, 1]`, not seconds.
- `SnapshotBuffer.push` binary-searches by `serverTime`, rejects duplicate timestamps, and trims oldest snapshots beyond `maxCount` so out-of-order UDP arrivals never scramble interpolation order or leak memory.

## Pitfalls

- **Forgetting to multiply velocities by `dt` in cubic Hermite:** Using raw `s0.vel` instead of `s0.vel * dt` produces huge loops between snapshots whenever `dt != 1.0` (at `20 Hz`, tangents are `20x` too large!).
- **Interpolating yaw linearly without shortest-arc wrapping:** Naive `a + (b - a) * u` spins a character `340 deg` backwards across the `+170 deg -> -170 deg` seam. Always wrap `b - a` into `(-pi, pi]` before multiplying by `u`.
- **Setting `interpDelay` smaller than `1 * serverTickInterval + maxJitter`:** Running with `interpDelay = 0.04 s` on a `20 Hz` (`0.05 s`) stream forces the entity into constant extrapolation and snap-back every single tick. Start at `2 * tickInterval` (`0.10 s`).
- **Unbounded dead-reckoning during packet loss:** Extrapolating `pos + vel * extrapDt` indefinitely sends a sprinting character straight through walls and off the map during a 2-second LTE hiccup. Always cap extrapolation at `maxExtrapSec` (`0.15` to `0.25 s`) and blend back smoothly on recovery.
- **Updating `estServerTime` directly from raw packet arrival times:** Network jitter causes `serverTime` to jump backwards and forwards relative to wall-clock time, making entities stutter or step backwards. Advance `estServerTime` monotonically with bounded `+/-5%` skew correction.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 SnapshotInterpolation.swift main.swift -o /tmp/t_interp && /tmp/t_interp && rm -f /tmp/t_interp
```

To regenerate the trajectory and packet-drop chart from `--dump`:

```bash
python3 -B render.py
```

`main.swift` runs 12 distinct `check(...)` assertions verifying: exact timestamp match, midpoint linear average, cubic Hermite accuracy advantage (`>20x` lower RMS error than linear) on curved `20 Hz` motion, shortest-arc yaw across `+170 deg` to `-170 deg`, out-of-order late snapshot insertion, duplicate timestamp rejection, bounded dead-reckoning clamp past `maxExtrapSec`, smooth post-blackout recovery without a teleport spike, strictly monotonic `60 Hz` output under `+/-18 ms` arrival jitter, smooth `+40 ms` clock-skew convergence plus `500 ms` hard snap, ring buffer memory eviction across 500 snapshots, and determinism with throughput measurement.

## Try this

1. **Test Hermite overshoot on a sudden stop:** Feed two snapshots where `s0` moves at `+12 u/s` and `s1` hits a wall (`vel = 0`, same `pos`) and inspect the Hermite curve; add a velocity-clamping heuristic (or fall back to `.linear` when `simd_dot(v0, p1 - p0) < 0`) to eliminate wall-bounce overshoot.
2. **Sweep `interpDelay` under heavy jitter:** Increase arrival jitter in check #9 from `+/-18 ms` to `+/-45 ms` and measure how often `.extrapolated` triggers at `interpDelay = 0.08 s`, `0.12 s`, and `0.16 s`.
3. **Extend to 3D with quaternion slerp:** Replace `SIMD2<Double>` with `SIMD3<Double>` and `yaw` with `simd_quatd` using `simd_slerp` (flipping the second quaternion's sign whenever `simd_dot(q0, q1) < 0` for shortest-arc rotation).
