# Dash and dodge

![Dash speed, i-frame window, recharge and input buffer](media/dash-timeline.png)

## What it is

A dash controller: a short burst of movement in a locked direction, with a window of invulnerability inside it, a recharge (cooldown) and an input buffer so a press that arrives slightly too early still fires the moment the dash is ready. It optionally holds several charges. The controller returns a velocity that replaces normal movement while dashing.

## When to use / when not

Use it for action games with a dodge roll or dash: roguelikes, brawlers, shmups, platformers. Do not use it when dodging is a slow, committed animation with long recovery (use a move in `melee-combo-system` instead), or when you want physics-driven shoves (use `knockback-and-launch`).

## How it works

- **Distance** = `speed * duration` = 14 * 0.18 = 2.52 units. We shape the speed over the dash: `factor(p) = 1.25 - 0.5 p`, so it starts at 17.5 and ends at 10.5. It averages exactly 1.0, so the distance does not change but the dash feels explosive and ends softly.
- **I-frames** cover only part of the dash (0.02 to 0.14 s, 0.12 s total, 67%). Starting a little late and ending a little early rewards good timing instead of making the dash a free pass.
- **Recharge** takes 0.45 s measured from the start of the dash, so the cooldown includes the dash itself: effective downtime is `0.45 - 0.18 = 0.27 s`. With `maxCharges = 2`, the first spent charge starts the timer and each completed timer returns one charge.
- **Buffer**: a press sets `buffer = 0.12 s` that counts down. If the dash is ready while `buffer > 0` it fires. So a press up to 0.12 s early works, 0.25 s early is lost (see picture).
- **Direction is locked** when the dash starts: aim vector if the stick is held, otherwise the facing direction. Steering during the dash would make it a floaty slide.

Starting guesses (ours):

| Parameter | Typical range | Notes |
|---|---|---|
| duration | 0.12 to 0.25 s | below 0.1 is a teleport, above 0.3 is a roll |
| distance | 1.5 to 4 character widths | must clear one enemy attack radius |
| i-frame share | 40 to 80% of the dash | 100% makes it a cheat button |
| recharge | 0.3 to 1.5 s | spammable dashes need less damage tolerance |
| input buffer | 0.08 to 0.15 s | the same as jump buffer |
| charges | 1 to 3 | more charges, longer recharge |

## Code walk-through

`Dash.swift` (about 80 lines). The heart of `update`:

```swift
buffer = pressed ? cfg.bufferTime : max(0, buffer - dt)

if !isDashing, buffer > 0, charges > 0 {
    if charges == cfg.maxCharges { rechargeLeft = cfg.rechargeTime }
    charges -= 1
    buffer = 0
    elapsed = 0
    started = true
    // lock direction: aim if present, else facing
}

guard isDashing else { return DashOutput(velocity: nil, invulnerable: false, started: false) }
let mid = min(1, (elapsed + dt / 2) / cfg.duration)
let sp = cfg.speed * cfg.speedFactor(mid)
let inv = elapsed >= cfg.iframeStart && elapsed < cfg.iframeEnd
elapsed += dt
if elapsed >= cfg.duration { elapsed = -1 }
```

- The speed curve is sampled at the middle of the frame, which keeps the integrated distance accurate at any `dt`.
- The output is a velocity or `nil`, so movement code is `velocity = dash.velocity ?? normalMovement()`.
- `invulnerable` plugs into `invincibility-frames`: call `grantInvulnerability` while it is true.
- `chargeProgress` gives a 0 to 1 value for a cooldown ring in the HUD.

## Pitfalls

1. **Cooldown from the end of the dash.** Feels sluggish, and a long dash then has a hidden extra cooldown. Count from the start (or document otherwise).
2. **I-frames for the whole dash plus recovery.** Players chain dashes through every attack. Keep a gap, and tell the player with a visual cue exactly when they are safe.
3. **No buffer.** Players press dash at the instant of the cooldown ending and nothing happens. Add 0.1 s.
4. **Dashing into walls.** Use swept collision (see `tunnelling-swept-collision`): 14 units/s is fine at 60 Hz, but 40 units/s is not.
5. **Direction re-read every frame.** The dash curves with the stick. Lock at start.
6. **Frame counters.** "10 frames of i-frames" differs between 60 and 120 Hz screens. Store seconds.
7. **Ignoring input during the dash.** A press during the dash should be buffered, not discarded, so combos with an attack after the dash feel responsive.

## How we test it

`main.swift` has 12 checks: a press starts the dash in the same frame; it lasts 0.18 s and covers 2.52 units; i-frames last 0.12 s; speed eases from about 17.5 to 10.5; steering mid-dash does not change direction; no aim uses facing; spamming dashes fire exactly 0.45 s apart; a press 0.10 s early is buffered and 0.20 s early is lost; two charges allow two back to back dashes and make the third wait; idle has no velocity or i-frames and a full ring; the ring reads about 50% half way.

```
swiftc -O Dash.swift main.swift -o dash && ./dash
python3 render.py      # rewrites media/dash-timeline.png (Pillow only)
```

## Try this

1. Make the i-frame window 100%, then 30%, and play a bullet-hell test. Where does dashing stop being a skill?
2. Add an end-lag (0.08 s of no input after the dash) and compare how it changes the pacing of fights.
3. Add a "perfect dodge": if an attack hitbox overlaps during i-frames, trigger 0.3 s of slow motion once per dash.
