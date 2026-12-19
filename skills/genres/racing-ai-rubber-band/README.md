# Racing AI Rubber-Banding

![AI speed multiplier curve with deadband rails and 3-lap race gap comparison](media/rubber-band.png)

## What it is

A deterministic multi-lap racing AI pace controller in Swift. It measures the signed distance gap between each AI car and the player along a normalized circuit, applies a C1-smooth bounded speed multiplier (`[0.90x .. 1.08x]`) outside a `+/- 5 m` natural-racing deadband, and fades all catch-up boost smoothly to `1.0x` across the final stretch so the AI never warps past a skilled player at the finish line.

## When to use / when not

Use this pattern for arcade racers, kart games, and solo career modes where keeping the pack visually close makes races dramatic, yet skilled players still expect honest physics and earned victories.

Do not use it when:
- building a pure motorsport simulation or esports time-trial league: competitive players reject any hidden pace scaling and prefer fixed AI skill ratings plus drafting/slipstream physics;
- races are strictly multiplayer PvP with no AI grid fillers;
- you need rubber-banding to compensate for broken track pathfinding or constant AI crashes: fix steering and braking curves first, then apply tight bounds (`<= +/- 8%`) only for pacing polish.

## How it works

1. **Signed circuit gap & normalized race progress**: Each racer integrates distance along `totalDistance = lapLengthMeters * totalLaps` (here 3 laps x 1000 m = 3000 m), modulated by three smooth cornering braking zones per lap. `gapMeters = aiDistance - playerDistance` (negative when AI trails, positive when AI leads), and `raceProgress = min(1, max(playerDist, aiDist) / totalDistance)`.
2. **Deadband + C1 smoothstep rails**: Inside `|gapMeters| <= deadbandMeters` (`+/- 5 m`), the multiplier is strictly `1.0` so close wheel-to-wheel duels run on pure vehicle pace. Beyond the deadband, normalized error `t = clamp((|gap| - deadband) / rampSpan, 0, 1)` feeds cubic Hermite `smoothstep(t) = 3t^2 - 2t^3`:
   - Trailing (`gap < -5 m`): `boost = (maxScale - 1.0) * smoothstep(t)` (bounded at `1.08x`).
   - Leading (`gap > +5 m`): `slowdown = (1.0 - minScale) * smoothstep(t)` (bounded at `0.90x`).
3. **Final-stretch fairness taper**: Catch-up boost is multiplied by a smooth taper `1.0 -> 0.0` across `raceProgress in [0.85, 0.95]` and stays strictly `0.0` throughout `[0.95, 1.00]` (the final 15% of lap 3). Leading slowdown remains allowed, while trailing boost is completely off on the finish straight.

Tuning parameters and measured behavior (Apple Silicon laptop class, release build `-O`, 3-lap 3000 m circuit, AI base speed `60.0 m/s`, fixed `dt = 1/60 s`):

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| `minScale` / `maxScale` rails | `0.90x` / `1.08x` | GUESS | Keeps pace shifts subtle enough to feel plausible |
| `deadbandMeters` / `rampSpanMeters` | `5.0 m` / `45.0 m` | GUESS | Natural duels inside `+/- 5 m`; full rail at `50 m` gap |
| Final-stretch boost taper `[start, zero]` | `[0.85, 0.95]` progress | GUESS | Boost fades in last 15% of race; strictly `1.0x` on final 15% of lap 3 |
| Faster player (`62.5 m/s`), No Rubber-Band | `59.86 m` avg gap, `-125.34 m` finish | MEASURED | Lonely blowout; player wins by 125 m |
| Faster player (`62.5 m/s`), Uncapped | `3.37 m` avg gap, `1.043x` finish mult | MEASURED | Glues AI to bumper and still boosts across finish line |
| Faster player (`62.5 m/s`), Bounded Fair | `24.28 m` avg gap, `-41.38 m` finish, `1.000x` finish mult | MEASURED | `2.47x` tighter pack than No RB; player wins `100 / 100` seeds |
| Slower player (`57.5 m/s`), No RB vs Bounded Fair | `62.59 m` vs `21.86 m` avg gap | MEASURED | Cuts AI runaway lead from `+131.5 m` to `+26.1 m` |
| 100 full 3-lap races at 60 Hz | `26.06 ms` total (`0.261 ms` / race) | MEASURED | Apple Silicon laptop class, Swift `-O` |

## Code walk-through

Files: `RubberBand.swift` (`RubberBandConfig`, `CircuitSpec`, `RaceSimulator`), `main.swift` (12 checks, `--stats`, `--dump`), `render.py` (renders `media/rubber-band.png`).

The core bounded pace controller in `RubberBand.swift` fits in 30 lines:

```swift
case .boundedFair:
    let absGap = abs(gapMeters)
    if absGap <= deadbandMeters {
        return 1.0
    }
    let t = (absGap - deadbandMeters) / max(1e-6, rampSpanMeters)
    let blend = Self.smoothstep(t)

    if gapMeters < 0 {
        // AI trailing: boost toward maxScale, subject to final-stretch fairness taper
        let boost = (maxScale - 1.0) * blend
        let taper: Double
        if raceProgress <= taperStartProgress {
            taper = 1.0
        } else if raceProgress >= taperZeroProgress {
            taper = 0.0
        } else {
            let u = (raceProgress - taperStartProgress) / max(1e-6, taperZeroProgress - taperStartProgress)
            taper = 1.0 - Self.smoothstep(u)
        }
        return 1.0 + boost * taper
    } else {
        // AI leading: ease off smoothly toward minScale
        let slowdown = (1.0 - minScale) * blend
        return 1.0 - slowdown
    }
```

Using `smoothstep` on both the gap ramp and the final-stretch taper guarantees continuous first derivatives everywhere, so the AI never snaps abruptly in speed when crossing the `+/- 5 m` deadband or entering the `85%` taper zone.

## Pitfalls

- **Step discontinuities at the deadband edge**: Jumping straight from `1.0x` to `1.08x` at `gap == -5 m` makes AI cars visibly surge and brake around the player's mirrors. Always ramp smoothly with zero slope at the deadband boundary.
- **Forgetting to disable boost on the final straight**: Even a modest `1.08x` boost in the last 150 meters lets a trailing AI pass a player who drove cleanly all race, which players immediately perceive as cheating. Taper boost strictly to `0.0` before the final straight.
- **Wide uncapped speed bounds (`> 1.15x`)**: When an AI recovers from a crash at `1.4x` top speed, players notice impossible cornering speeds on the minimap. Cap `maxScale` around `1.06` to `1.10` and `minScale` around `0.88` to `0.92`.
- **Measuring gap by Euclidean distance instead of spline progress**: On hairpin circuits or figure-8 tracks, a car one lap behind can sit 10 meters away in 3D space. Always compute signed gap along unwrapped track progress (`lap * lapLength + s`).
- **Tying rubber-band boost to engine RPM audio without clamping**: Scaling raw velocity by `1.08x` without decoupling audio pitch or top-speed HUD indicators reveals the illusion. Apply gentle scaling to cornering grip and mid-range acceleration first.

## How we test it

Compile and run the 12 verification checks:

```sh
swiftc -O -swift-version 5 RubberBand.swift main.swift -o /tmp/t_racing && /tmp/t_racing && rm -f /tmp/t_racing
```

Optional stats and visualization generation:

```sh
swiftc -O -swift-version 5 RubberBand.swift main.swift -o /tmp/t_racing && /tmp/t_racing --stats && rm -f /tmp/t_racing
python3 -B render.py
```

The 12 assertions verify: exact `1.0` multiplier inside the `+/- 5 m` deadband, monotonic trailing boost capped at `maxScale`, monotonic leading slowdown capped at `minScale`, C1 continuity (max delta `< 0.004` per 0.5 m across `[-100, +100] m`), smooth final-lap boost taper to exact `1.0` on the final stretch, preserved leading slowdown on the final stretch, tighter average gap vs no rubber-band for both faster and slower players, decisive faster-player victory under fair rails, uncapped aggressive overshoot vs bounded compliance, bit-for-bit seed determinism, and 100% player win consistency across 50 faster-player races under 250 ms.

## Try this

1. Narrow `deadbandMeters` from `5.0` to `0.0` and widen `maxScale` from `1.08` to `1.20` in `RubberBandConfig.boundedFair`, then re-run `--stats` to see how quickly `meanAbsGap` collapses toward the artificial uncapped bumper-glue behavior.
2. Add a second AI rival with `aiBaseSpeed = 61.0` and make each AI track `gap = aiDist - playerDist` independently to verify how a pack of 3 cars stretches naturally instead of stacking on one point.
3. Shift `taperStartProgress` to `0.70` and `taperZeroProgress` to `0.85` (turning off catch-up boost for the entire second half of lap 3) and re-render `media/rubber-band.png` to compare the final-lap gap divergence.
