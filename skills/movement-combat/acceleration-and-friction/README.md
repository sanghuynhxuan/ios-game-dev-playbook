# Acceleration and friction

![Speed over time on ground, ice and in the air](media/accel-ice-air.png)

## What it is

A one-axis velocity model that turns an input value (-1 to 1) into smooth speed: how fast you ramp up, how fast you stop, how hard you can turn around, how much control you keep in the air, and what happens when something pushes you past top speed. The same function covers a normal floor and ice by scaling ground rates with one number, `grip`.

## When to use / when not

Use it for any character, vehicle or cursor that should feel weighty but responsive: platformers, top-down shooters (run it per axis, or on a 2D vector, see Try this), brawlers. Do not use it when you want instant, digital movement (puzzle games, grid steps) or when a physics engine already integrates forces for you (then tune friction and drag in the engine instead). Rolling, drifting cars need a lateral-grip model, not this.

## How it works

Every frame we pick a **target** velocity (`input * maxSpeed`) and a **rate** (units/s squared), then move the current velocity toward the target by `rate * dt`, never overshooting. The only decision is which rate:

| Situation | Rate used |
|---|---|
| No input | `decel` |
| Input same direction as velocity | `accel` |
| Input opposite to velocity | `turnAccel` (bigger, so reversals feel snappy) |
| Analog stick eased off but still pushing | `decel` |
| Airborne | the above, scaled by `airAccelScale` / `airDecelScale` |
| Faster than `maxSpeed` and pushing the same way | `overspeedDecel` toward `maxSpeed`, never adds speed |

Ground rates are multiplied by `grip`. With the defaults (`maxSpeed 6`, `accel 40`, `decel 50`):

- Time to top speed: `6 / 40 = 0.15 s`. On ice (`grip 0.1`) it is `1.5 s`.
- Stopping time: `6 / 50 = 0.12 s`; on ice `1.2 s`.
- Stopping distance: `v^2 / (2 * decel)` = `0.36` units on grip, `3.6` units on ice (ten times, because grip scales the deceleration linearly).

Because we move by `rate * dt` toward a fixed target, the velocity is exactly frame-rate independent (the check compares 60 and 240 Hz). Position, which integrates velocity, is only approximately independent.

Starting guesses (these are our numbers, tune to your world scale; units are "tiles per second" if one tile = one unit):

| Parameter | Typical range | Feel |
|---|---|---|
| time to top speed (`maxSpeed/accel`) | 0.05 to 0.25 s | below 0.08 reads as instant, above 0.25 as sluggish |
| stop time (`maxSpeed/decel`) | 0.04 to 0.2 s | shorter than accel makes the character "stick" to the ground |
| `turnAccel / accel` | 1.5 to 3 | higher makes reversal crisp, too high looks like a teleport |
| `airAccelScale` | 0.4 to 1.0 | 1.0 is "full air control" (Mario-like is lower, Celeste-like is high) |
| `airDecelScale` | 0.05 to 0.3 | low keeps momentum after letting go |
| ice `grip` | 0.05 to 0.2 | 0.1 is clearly slippery but still steerable |
| mud `grip` | 1.5 to 3 | heavy surfaces can also lower `maxSpeed` instead |

## Code walk-through

`Movement.swift` is about 50 lines. The core:

```swift
func stepVelocity(_ v: Double, input: Double, grounded: Bool, grip: Double = 1,
                  params p: MoveParams, dt: Double) -> Double {
    let inp = max(-1, min(1, input))
    let ground = grounded ? grip : 1

    if inp != 0, abs(v) > p.maxSpeed, (v < 0) == (inp < 0) {
        let target = (inp < 0 ? -1.0 : 1.0) * p.maxSpeed
        return moveToward(v, target, p.overspeedDecel * ground * dt)
    }

    let target = inp * p.maxSpeed
    let rate: Double
    if inp == 0 {
        rate = p.decel * (grounded ? grip : p.airDecelScale)
    } else if v != 0, (v < 0) != (inp < 0) {
        rate = p.turnAccel * (grounded ? grip : p.airAccelScale)
    } else if abs(target) < abs(v) {
        rate = p.decel * (grounded ? grip : p.airDecelScale)
    } else {
        rate = p.accel * (grounded ? grip : p.airAccelScale)
    }
    return moveToward(v, target, rate * dt)
}
```

- The first `if` is the overspeed case. A knockback or dash can push you to 12 while `maxSpeed` is 6. If we simply clamped, the impulse would vanish in one frame. Instead the extra speed bleeds slowly and holding forward cannot add to it.
- `moveToward` is the key helper: it steps by `maxDelta` but snaps to the target when close. This is why speed never jitters around zero.
- Airborne uses scales instead of `grip`: grip is a property of the floor, so it must not affect you when you are not touching it.
- `timeToMax` and `stoppingDistance` are the closed forms from the table, handy for level design ("a gap of 4 units needs a run-up of ...").

## Pitfalls

1. **Multiplying velocity by a friction factor each frame** (`v *= 0.9`). That is frame-rate dependent and never reaches zero. Move toward the target by `rate * dt` instead, or use `v *= exp(-k * dt)` if you really want exponential drag.
2. **Clamping speed after adding knockback.** It deletes the launch. Keep an overspeed branch (or a separate knockback velocity that is added on top of input velocity).
3. **Same acceleration for starting and turning.** Reversing then feels like steering a boat. Use a bigger `turnAccel`.
4. **Applying ground grip in the air.** Jumping off ice then gives you ice control mid-air. Read grip only when grounded.
5. **Oscillating around zero.** Naive `v -= sign(v) * decel * dt` flips sign every frame at low speed. `moveToward` snaps to the target.
6. **Tuning with a 60 Hz feel only.** Run the frame-rate check: if your velocity differs at 30, 60 and 120 Hz your integration is wrong.
7. **Diagonal speed on 2D input.** Running this per axis gives sqrt(2) faster diagonals. Apply it to a vector and clamp the length.

## How we test it

`main.swift` runs 13 checks and prints `all checks PASS`. They prove: top speed is reached at exactly `maxSpeed/accel` and never exceeded by input; velocity is identical at 60 and 240 Hz; stop time is about 0.12 s on grip and 1.2 s on ice; the closed-form stopping distance matches a 1 kHz simulation; reversing changes velocity faster than accelerating; air accel is weaker but non-zero and momentum is mostly kept in the air; overspeed bleeds slowly and holding forward never adds to it; half stick settles at half speed.

Run it:

```
swiftc -O Movement.swift main.swift -o accel && ./accel
```

Re-render the picture with `python3 render.py` (needs Pillow only; the Python mirrors the Swift maths).

## Try this

1. Set `grip` to 0.02 and hold left then right. Find the lowest `turnAccel` that still lets you turn in under a second.
2. Make `airAccelScale` 1.0 and `airDecelScale` 1.0, then 0.0. Describe how a jump across a gap feels in each case.
3. Port it to 2D: keep a `SIMD2<Double>` velocity, target = `inputVector * maxSpeed`, move the vector toward the target by `rate * dt` (length-limited). Compare diagonal speed with the per-axis version.
