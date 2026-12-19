# Jump physics

![Jump arcs: tap, held 8 frames, full hold, coyote jump](media/jump-arcs.png)

## What it is

A jump controller where designers type two numbers they can feel (apex height and time to apex) and gravity and takeoff speed are derived from them. On top sit the four things that make a platformer jump feel fair: variable height (let go early, jump lower), heavier falling, fast fall, and two input forgiveness windows, coyote time and a jump buffer.

## When to use / when not

Use it for any side-view character that jumps: platformers, runners, brawlers, metroidvanias. Do not use it for floaty physics-driven bodies (ragdolls, vehicles, anything a physics engine integrates for you) or for games with a fixed, scripted jump arc where you would rather play an animation curve. For top-down games "jump" is usually a timed invulnerability, see `dash-and-dodge`.

## How it works

Constant acceleration gives closed forms. With apex height `h` and time to apex `t`:

```
g  = 2h / t^2          (h = 2.5, t = 0.4  ->  g = 31.25)
v0 = 2h / t = g * t    (                       v0 = 12.5)
```

Per frame, with the vertical speed `vy` and a gravity multiplier `m`:

```
dy = vy*dt - 0.5*(g*m)*dt^2        // exact for constant accel inside the frame
vy = max(vy - g*m*dt, -terminal)
```

The multiplier is what shapes the arc:

| Situation | Multiplier | Why |
|---|---|---|
| Rising, button held | 1.0 | the designed arc |
| Rising, button released | `releaseGravityMult` (2.8) | variable jump height: stopping the rise early |
| Falling | `fallGravityMult` (1.5) | falling faster than rising feels snappy, less floaty |
| Falling, down held | fall x `fastFallMult` (2.0) | fast fall, terminal speed raised 1.5x |

Release math: after letting go at speed `v`, the remaining rise is `v^2 / (2 * g * 2.8)`. A one-frame tap leaves about 1.0 unit of the 2.5, so min height is about 40% of full. Held 8 frames gives 1.87.

Forgiveness windows:

- **Coyote time**: `coyote` is set to `coyoteTime` every frame you are grounded and counts down when you are not. A press is valid while `coyote > 0`. Jumping spends it (set to 0), so you cannot also double jump.
- **Buffer**: `buffer` is set to `bufferTime` on every press and counts down. When `buffer > 0` and `coyote > 0` at the same time, the jump fires. Landing within 0.1 s after pressing therefore jumps on touchdown.

Starting guesses (ours; tune by feel):

| Parameter | Typical range | Notes |
|---|---|---|
| apex height | 2 to 4 times character height | decides which gaps are possible |
| time to apex | 0.3 to 0.55 s | below 0.3 is twitchy, above 0.55 floaty |
| release gravity mult | 2 to 4 | min jump should be 30 to 50% of full |
| fall gravity mult | 1.3 to 2 | 1.0 is symmetric and floaty |
| terminal speed | 1.5 to 2.5 times `v0` | keeps long falls readable and collisions safe |
| coyote time | 0.05 to 0.15 s (3 to 9 frames at 60) | longer feels like cheating past 0.15 |
| buffer time | 0.08 to 0.15 s | most useful at landings in tight rhythm sections |

## Code walk-through

`Jump.swift` (about 55 lines). The part that matters:

```swift
coyote = grounded ? cfg.coyoteTime : max(0, coyote - dt)
buffer = pressed ? cfg.bufferTime : max(0, buffer - dt)

var jumped = false
if buffer > 0 && coyote > 0 {
    vy = cfg.jumpSpeed
    buffer = 0
    coyote = 0
    jumped = true
}
if grounded && !jumped { vy = 0; return (0, false) }

var mult = 1.0
if vy > 0 { if !held { mult = cfg.releaseGravityMult } }
else { mult = cfg.fallGravityMult * (down ? cfg.fastFallMult : 1) }

let g = cfg.gravity * mult
let dy = vy * dt - 0.5 * g * dt * dt
vy = max(vy - g * dt, -cfg.terminalSpeed * (down ? 1.5 : 1))
return (dy, jumped)
```

- The controller does not own position or collision. You pass in `grounded` (your own ground test at the start of the frame) and apply the returned `dy`. That keeps it usable with SpriteKit, a custom Metal renderer or a physics body.
- The jump is decided before gravity, in the same frame as the press, so a buffered jump on landing has zero latency.
- `dy` uses the `0.5*g*dt^2` term so the apex height does not depend on the frame rate as much as plain Euler would (the check allows 2%).
- Both timers are spent on use: `buffer = 0` stops one press from firing twice, `coyote = 0` stops a double jump.

## Pitfalls

1. **Tuning gravity and jump speed by hand.** They interact, and level geometry depends on the actual height. Derive them from `h` and `t`.
2. **Cutting velocity on release** (`vy *= 0.5` once). It works, but a one-frame tap and a late tap behave differently and it is hard to reason about. A gravity multiplier gives a smooth family of heights.
3. **Forgetting to spend coyote time.** The classic bug: walk off a ledge, press jump twice, get two jumps.
4. **Grounded flag from a stale frame.** If `grounded` comes from last frame's collision after you moved, buffered jumps lag one frame. Run collision, then the controller.
5. **Buffer longer than the shortest jump.** With a 0.2 s buffer a player who mashes will bunny hop forever. Keep it at about 0.1 s.
6. **No terminal speed.** At high fall speeds the player tunnels through thin floors, see `tunnelling-swept-collision`.
7. **Variable height applied while falling.** Only the rising branch looks at `held`; releasing the button on the way down must not change anything.

## How we test it

`main.swift` has 14 checks and prints `all checks PASS`. They prove: `g = 31.25` and `v0 = 12.5` for the default design; a held jump reaches 2.5 units within 2% at 0.4 s; a tap goes under half height, but over 0.3; heights are monotonic in hold time; falling is quicker than rising; fast fall is faster again and speeds are capped; a jump 4 frames after leaving a ledge works and 9 frames after does not; a press 4 frames before landing jumps on touchdown and 9 frames before is forgotten; a coyote jump cannot be repeated in the air.

```
swiftc -O Jump.swift main.swift -o jump && ./jump
python3 render.py      # rewrites media/jump-arcs.png (Pillow only)
```

## Try this

1. Set `fallGravityMult` to 1.0, then 2.0, with everything else equal. Which one lets you land precisely on a small platform? (Most people prefer 1.4 to 1.8.)
2. Add a second jump ("double jump") with its own `jumpsLeft` counter that resets when grounded. Check that coyote jumps still count as the first jump.
3. Replace the release multiplier with a "jump cut": if the button is released while `vy > 0`, set `vy = min(vy, cutSpeed)`. Plot both arcs for taps and compare.
