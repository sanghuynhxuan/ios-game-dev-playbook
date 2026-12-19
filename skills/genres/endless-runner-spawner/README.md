# Endless runner spawner

![Endless runner spawner: 3-lane corridor strip with lookahead bot path, speed ramp, and difficulty weight curves](media/runner.png)

## What it is

A deterministic 3-lane endless runner chunk spawner powered by a seeded SplitMix64 generator, chunk difficulty weighting (`easy`, `medium`, `hard`), a clamped speed ramp over run distance, and a live speed-aware transition validator that guarantees every spawned chunk can be navigated from the previous chunk's reachable exit lanes within the player's lane-switch time budget. Includes both a lookahead bot and a reckless zero-steering baseline bot to validate solvability and lethality automatically.

## When to use / when not

Use this pattern for lane-based endless runners, highway dodgers, subway-style obstacle streams, or rhythm-corridor games where procedural chunks must stay fair as forward speed increases.

Do not use it for open-world free-steering games without discrete lanes or for physics-driven destructible tracks where obstacle reachability depends on rigid-body debris rather than fixed lane geometry.

## How it works

The spawner stitches 4-row chunk templates (`rowSpacing = 6.5 m`, `transitionGap = 7.5 m`) along a forward distance axis `z`.

1. **Speed ramp.** Forward speed climbs linearly from `baseSpeed = 12.0 m/s` at `0 m` to `maxSpeed = 28.0 m/s` at `rampDistance = 800 m`, then clamps flat at `28.0 m/s`.
2. **Difficulty weighting.** A normalized progress factor `t = clamp(z / 750, 0, 1)` shifts sampling weights from `(72% easy, 24% medium, 4% hard)` at the start to `(10% easy, 35% medium, 55% hard)` past `750 m`.
3. **Speed-aware reachability propagation.** Before accepting a candidate chunk, `TransitionValidator.propagateReachableLanes` computes how many lane shifts fit in the available travel time between consecutive rows:

```
timeBudget = gapMeters / speed
maxShifts  = floor(timeBudget / laneSwitchTime)
```

At `12 m/s` with `laneSwitchTime = 0.20 s`, a `7.5 m` chunk gap yields `0.625 s`, allowing `maxShifts = 3` (any lane to any lane). At `maxSpeed = 28 m/s`, the same `7.5 m` gap yields `0.268 s`, so `maxShifts = 1`: a runner exiting on lane `0` can reach lanes `0` or `1`, but a chunk whose only entry opening is lane `2` is rejected before it ever spawns. The validator propagates the reachable lane set through every row of the candidate chunk and stores the resulting exit set for the next spawn step.

### Parameters and measured 10-seed results

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| `baseSpeed` / `maxSpeed` | `12.0` / `28.0 m/s` | GUESS | Clamps at `rampDistance = 800 m` |
| `rowSpacing` / `transitionGap` | `6.5 m` / `7.5 m` | GUESS | At `28 m/s`, allows 1 shift per row (`0.232 s >= 0.20 s`) |
| `laneSwitchTime` | `0.20 s` per lane | GUESS | Includes reaction and slide duration |
| Barrier cell density (1000 m) | `42.6%` (`0.426`) | MEASURED | Bounded safely below 2/3, zero 3-blocked rows |
| Lookahead bot min survival (10 seeds) | `1000 m / 1000 m` (100%) | MEASURED | Apple Silicon laptop class, zero impossible transitions |
| Lookahead bot avg coins / lane switches | `103.6` coins / `62.0` switches | MEASURED | Averaged across 10 distinct seeds over 1000 m |
| Reckless zero-steer bot avg survival | `54.4 m` | MEASURED | Confirms obstacles actively threaten idle players |

## Code walk-through

The reachability propagator in `EndlessRunnerSpawner.swift` tracks which lanes remain legal from entry through every row of a candidate chunk:

```swift
public static func propagateReachableLanes(
    from startLanes: Set<Int>,
    through rows: [[CellKind]],
    entryGap: Double,
    rowSpacing: Double,
    speed: Double,
    laneSwitchTime: Double
) -> Set<Int> {
    var current = startLanes
    for (idx, row) in rows.enumerated() {
        let dist = (idx == 0) ? entryGap : rowSpacing
        let timeBudget = dist / max(0.1, speed)
        let maxShifts = Int(floor(timeBudget / max(1e-4, laneSwitchTime)))
        var next: Set<Int> = []
        for lane in 0..<3 where row[lane] != .barrier {
            for prev in current {
                if abs(lane - prev) <= maxShifts {
                    next.insert(lane)
                    break
                }
            }
        }
        if next.isEmpty {
            return []
        }
        current = next
    }
    return current
}
```

- Tracking the full reachable set `Set<Int>` instead of a single assumed lane avoids false rejections when a chunk offers two valid paths that rejoin later.
- Returning an empty set immediately filters out any chunk that becomes unsolvable at the live speed, falling back across the library or a safe recovery row so the spawner can never deadlock.
- Using `SplitMix64` instead of system randomness makes any bug report reproducible from a single 64-bit seed.

## Pitfalls

1. **Validating chunks at base speed only.** A 2-lane jump across `7.5 m` feels effortless at `12 m/s` (`0.625 s`) and physically impossible at `28 m/s` (`0.268 s`). Always validate transitions using `config.speed(at: cursorZ)`.
2. **Checking only chunk entry instead of internal row spacing.** Even if row 0 is reachable from the previous chunk, an internal 2-lane weave inside a hard chunk can trap the player if `rowSpacing / maxSpeed < laneSwitchTime`. Propagate reachability row-by-row through the whole chunk.
3. **Unclamped speed ramps.** Letting speed grow without a ceiling eventually pushes `rowSpacing / speed` below `laneSwitchTime`, turning every 1-lane shift into an unfair wall. Pair speed ramps with a hard `maxSpeed` clamp or scale `rowSpacing` proportionally to speed.
4. **Purely random cell generation without row invariants.** Placing barriers independently per cell with probability `p = 0.5` creates an all-3-lanes-blocked wall on 12.5% of rows (`0.5^3`). Author curated templates or enforce `barrierCount <= 2` explicitly.
5. **Testing solvability without a zero-steering baseline.** A bot surviving 1000 m proves nothing if the track is empty. Running a reckless zero-steering bot alongside the lookahead bot verifies that obstacles genuinely require active dodging.

## How we test it

Compile and run the 12 verification checks:

```
swiftc -O -swift-version 5 EndlessRunnerSpawner.swift main.swift -o /tmp/t_runner && /tmp/t_runner && rm -f /tmp/t_runner
python3 -B render.py
```

`main.swift` verifies: zero all-3-lanes-blocked rows across 1000 m; live reachability across every consecutive transition; explicit validator rejection of a 2-lane jump at `maxSpeed` while accepting a 1-lane shift; difficulty weight migration from easy-dominant at `0 m` to hard-dominant at `800 m`; actual spawned hard-chunk share rising sharply past `700 m` over 8 seeds; monotonic speed ramp clamping cleanly at `maxSpeed`; bounded barrier density; lookahead bot surviving the full `1000 m` across 10 seeds while collecting coins; reckless zero-steering bot dying quickly (`54.4 m` average); bit-exact determinism for identical seeds; and layout diversity across different seeds.

## Try this

1. Raise `maxSpeed` in `SpawnerConfig` from `28.0` to `36.0` without changing `rowSpacing` (`6.5 m`) and run `main.swift` to see `TransitionValidator` fall back to safe recovery rows once `6.5 / 36.0 < 0.20 s`.
2. Add a `.jumpOver` low hurdle cell type that is passable on any lane if the player has a jump cooldown ready, and extend `propagateReachableLanes` with a `(lane, jumpReady)` state tuple.
3. Bias the lookahead bot's coin bonus from `2.5` to `15.0` (larger than the `10.0` lane-shift penalty) and re-run `render.py` to watch the bot weave aggressively for extra coins in `media/runner.png`.
