# Knockback and launch

![Trajectories of launches at 0 to 150 percent damage, with hit-stop and wall bounces](media/knockback-trajectories.png)

## What it is

The physics of "I hit you and you fly away": a launch speed that grows with the victim's damage and shrinks with weight, exponential drag that slows the flight to a stop, a hit-stop freeze before the launch so the hit has impact, and wall bounces that reflect the victim when it is fast enough. It is an impulse model, not a force model: you set a velocity once and let drag do the rest.

## When to use / when not

Use it for brawlers, beat-em-ups, arena games, boss hits, bombs, bumpers. Do not use it when the physics engine already owns your bodies (apply an impulse there and tune its damping), or for games where hits must never move the player (precision platformers often use a short fixed stagger instead).

## How it works

- **Launch speed**: `v0 = (baseSpeed + growth * damage) / weight`. Defaults: `6 + 0.05 * damage`, so 100% damage launches at 11 units/s, and a body twice as heavy at 5.5.
- **Drag**: `v *= exp(-drag * dt)` each frame (frame-rate independent). Integrating gives a total travel distance `v0 / drag` (11 / 3 = 3.7 units at 100%). Lowering drag gives longer, floatier flight; raising it gives a short shove.
- **Hit-stop**: on a hit, the victim (and the attacker, in your game code) freeze for 0.08 s. The launch velocity is stored as `pendingVel` and applied when the freeze ends. Hit-stop adds time but not distance.
- **Wall bounce**: when the victim crosses a wall, put it on the wall, then if the speed into the wall is at least `bounceMinSpeed` (4) and bounces `< maxBounces` (2), reflect that component with `restitution` 0.7 and freeze a short 0.05 s; otherwise zero the component (the victim stops against the wall or slides along it).
- **Recovery**: when speed falls under `stopSpeed` (0.5) the victim is `free` again.

Speed at a wall at distance `d`: `v = v0 - drag * d` (for exponential drag, speed falls linearly with distance), a handy design rule: "a wall 2 units away bounces anything launched above `4 + 6 = 10`". In the picture, 0% and 50% stop at the wall; 100% and 150% bounce.

Starting guesses (ours, tune by feel):

| Parameter | Typical range | Notes |
|---|---|---|
| base speed | 3 to 8 | the shove of a light hit at 0% |
| growth per damage % | 0.02 to 0.08 | makes late-game hits lethal ring-outs |
| drag | 2 to 5 /s | travel distance `v0/drag` |
| hit-stop | 0.04 to 0.12 s | 3 to 7 frames; heavier hits freeze longer |
| restitution | 0.5 to 0.9 | 1.0 never loses energy |
| bounce min speed | 3 to 6 | below this, walls just stop you |
| max bounces | 1 to 3 | prevents ping pong in small rooms |

## Code walk-through

`Knockback.swift` (about 90 lines). The essentials:

```swift
mutating func hit(direction: V2, params p: KnockbackParams) {
    pendingVel = direction.normalized * launchSpeed(p)
    vel = V2(0, 0)
    hitStopLeft = p.hitStop
    state = .hitStop
    bounces = 0
}

mutating func update(dt: Double, arenaMin: V2, arenaMax: V2, params p: KnockbackParams) {
    switch state {
    case .free: return
    case .hitStop:
        hitStopLeft -= dt
        if hitStopLeft <= 0 { vel = pendingVel; state = .launched }
        return
    case .launched: break
    }
    vel = vel * exp(-p.drag * dt)
    pos = pos + vel * dt
    // wall handling: reflect or stop (see file), bounce re-enters hit-stop for 0.05 s
    if state == .launched && vel.length < p.stopSpeed { vel = V2(0, 0); state = .free; bounces = 0 }
}
```

- `direction` is normalised inside, so callers can pass raw "victim minus attacker" vectors.
- The state machine is tiny on purpose (`free`, `hitStop`, `launched`). Combine it with `invincibility-frames` for hit-stun and with `state-machines` if it grows.
- The bounce reuses the hit-stop state, which gives the satisfying "thud" for free.
- Drag applies only while launched, so normal walking is unaffected; use `acceleration-and-friction` for that.

## Pitfalls

1. **Applying knockback as a force for one frame.** The result depends on frame rate. Set a velocity (an impulse) once.
2. **Freezing only the victim.** If the attacker keeps swinging through the freeze, the hit feels weightless. Freeze both (or the whole world) for the same time.
3. **Linear drag (`v -= k*dt`) with no clamp** gives negative speed and drifting backwards. Use `exp` drag or clamp at zero.
4. **No bounce cap.** In a small room a strong hit pinballs for seconds and trivialises or ruins fights.
5. **Launch direction from positions only.** Add an upward bias (for example 20 degrees) so ground hits lift the victim and lose less to friction.
6. **Knockback that ignores `maxSpeed`.** Combine with the overspeed branch from `acceleration-and-friction` or players cancel the knockback by holding forward.
7. **Hit-stop that uses real time.** Scale the simulation `dt` instead, or pause menus and slow-motion break it.

## How we test it

`main.swift` has 12 checks: speed is `(6 + 0.05 * damage) / weight` (11 and 5.5); more damage flies farther and heavier flies less; distance with drag equals `(v0 - stop) / drag` within 0.03; 60 Hz and 240 Hz agree within 0.1; a non-unit direction gives an identical launch; during hit-stop the position is frozen and afterwards the stored velocity is applied; hit-stop adds about 0.08 s but not distance; a fast hit reflects off the wall at 70% of its speed; a slow one stops at the wall; bounces are capped and the body becomes free again.

```
swiftc -O Knockback.swift main.swift -o kb && ./kb
python3 render.py      # rewrites media/knockback-trajectories.png (Pillow only)
```

## Try this

1. Add gravity (`vel.y -= g * dt`) and a floor, then give hits an upward angle. How does `drag` need to change so the arc still feels right?
2. Make restitution depend on the surface (rubber 0.9, stone 0.4) and add a "wall splat" with extra damage when the bounce is refused at high speed.
3. Scale hit-stop with damage dealt (`0.04 + 0.0008 * damage`) and compare how heavy hits feel against a constant 0.08 s.
