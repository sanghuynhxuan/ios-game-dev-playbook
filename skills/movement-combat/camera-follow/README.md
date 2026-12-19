# Camera follow

![Target path vs camera path with dead zone, look-ahead, bounds and shake](media/camera-follow.gif)

## What it is

A 2D side-view camera built from five small ideas: a dead zone (the target can wander without moving the camera), look-ahead (show more of where you are going), exponential smoothing (frame-rate independent easing), bounds clamping (never show outside the level) and trauma-based shake (screen shake that is deterministic and decays).

## When to use / when not

Use it for platformers, top-down games and any 2D game where the view follows a player. Not for cinematic cameras on rails (use a timeline, see `tween-and-timeline`) or 3D chase cameras (they need orbit and collision handling beyond this).

## How it works

Per frame, in this order:

1. **Look-ahead**: `want = clamp(vx / 6, -1, 1) * 2.5`; `lookAhead += (want - lookAhead) * (1 - exp(-3 dt))`.
2. **Dead zone**: focus = target + lookAhead. If focus leaves the box `center +- (1.0, 0.7)`, the goal is the position that puts the focus exactly on the box edge; otherwise the goal is the current centre.
3. **Smoothing**: `center += (goal - center) * (1 - exp(-followRate * dt))`. With `followRate = 6` the time constant is 1/6 s; about 95% of a jump is covered in 0.5 s. The `exp` form gives the same result at any frame rate.
4. **Clamp**: centre stays within `[bounds.min + viewHalf, bounds.max - viewHalf]` per axis; a level smaller than the view is centred.
5. **Shake**: `trauma` (0 to 1) decays linearly at 1.2/s; offset = `trauma^2 * 0.8 * noise(time * 16)`. Squaring makes small hits subtle and big hits violent. Noise is smooth value noise seeded per axis, a pure function of time, so replays shake identically.

| Parameter | Typical range (our starting guesses) | Notes |
|---|---|---|
| follow rate | 3 to 10 /s | below 3 feels drunk, above 10 feels rigid |
| dead zone | 5 to 15% of view size | bigger for precision platformers |
| look-ahead distance | 10 to 25% of view width | ease in slowly (rate 2 to 4) or it jitters on direction taps |
| max shake offset | 0.3 to 1.0 world units | add small rotation for big hits |
| trauma decay | 0.8 to 2 /s | explosion 0.6 trauma, hit 0.3, landing 0.15 |
| shake frequency | 10 to 25 Hz | lower is rolling, higher is rattle |

## Code walk-through

`Camera.swift` (about 100 lines). Core of `update`:

```swift
let want = max(-1, min(1, targetVelocity.x / cfg.lookAheadSpeedRef)) * cfg.lookAheadDistance
lookAhead += (want - lookAhead) * (1 - exp(-cfg.lookAheadRate * dt))

let focus = Vec2(target.x + lookAhead, target.y)
var goal = center
if focus.x > center.x + cfg.deadZoneHalf.x { goal.x = focus.x - cfg.deadZoneHalf.x }
else if focus.x < center.x - cfg.deadZoneHalf.x { goal.x = focus.x + cfg.deadZoneHalf.x }
// same for y

let k = 1 - exp(-cfg.followRate * dt)
center = center + Vec2((goal.x - center.x) * k, (goal.y - center.y) * k)
center = clamped(center, cfg)
trauma = max(0, trauma - cfg.traumaDecay * dt)
```

- The dead zone is evaluated against the smoothed centre, so the camera eases to the edge instead of snapping.
- `renderCenter` adds shake and clamps again, so shake never reveals the void outside the level (the cost: shake flattens against edges).
- Shake lives outside `center`: the follow logic never sees it, so shake cannot feed back into the follow.

## Pitfalls

1. **`pos += (goal - pos) * 0.1` per frame.** Frame-rate dependent (twice as fast at 120 Hz). Use `1 - exp(-rate * dt)`.
2. **Following the player's rendered position** (with squash, bob, shake). Follow the logical position.
3. **Look-ahead from input instead of velocity.** The camera lurches on a tap. Use smoothed velocity.
4. **Random shake each frame.** `Float.random` gives white noise (a buzz) and non-replayable runs. Use smooth noise of time.
5. **Linear trauma to offset.** Small hits look as big as large ones. Square it.
6. **Clamping before smoothing.** The goal then sits at the bound and the camera creeps toward it forever. Clamp the result.
7. **Pixel art shimmer.** Round the final camera position to whole pixels (after all of the above), not the intermediate state.

## How we test it

`main.swift` has 13 checks: wobbling inside the dead zone never moves the camera; a running target stays within dead zone plus lag and the camera travels with it; 60 and 240 Hz agree after 0.5 s; the view stays inside bounds even with a target far outside; a tiny level is centred; look-ahead leans right, left and returns to zero within its cap; noise is bounded and smooth; no trauma gives no shake; trauma caps at 1; shake stays within `trauma^2 * max`; trauma decays in `1/decay` s; shake is a pure function of time and the render centre stays clamped.

```
swiftc -O Camera.swift main.swift -o cam && ./cam
python3 render.py      # rewrites media/camera-follow.gif (Pillow only)
```

## Try this

1. Set the dead zone to zero and the follow rate to 20, then to 2. Which is better for a fast runner?
2. Add vertical look-ahead for falling (look down when `vy < -8`) so players can see where they land.
3. Add a "room lock": when the player enters a rectangle, swap `boundsMin/Max` and let the smoothing glide to the new room.
