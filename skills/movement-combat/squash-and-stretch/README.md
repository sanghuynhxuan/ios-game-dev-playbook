# Squash and stretch

![A rigid ball next to a squash and stretch ball](media/bouncing-ball.gif)

## What it is

A tiny spring that drives a sprite or mesh scale so things look soft and alive: stretched along the direction of travel when fast, flattened on impact, then wobbling back to rest. The scale is volume preserving (flatter means wider), which is the part that makes it read as "rubbery" and not as "glitchy resize".

## When to use / when not

Use it for characters landing and jumping, collectibles, UI buttons popping, projectiles, anything that should feel physical. Do not apply it to things that must look rigid (crates, metal, text you need to read, hitboxes). Never scale the collision shape with it: this is a visual layer on top of your physics, drive the render transform only.

## How it works

One number, `amount`, describes the deformation: `0` is rest, `+0.3` is 30% longer along the axis, `-0.3` is 30% shorter.

```
along  = 1 + amount
across = 1 / (1 + amount)      // area (2D) is preserved: along * across = 1
```

In 3D use `1/sqrt(along)` on both other axes so volume is preserved. `amount` is a damped spring:

```
a = -k * (amount - target) - c * velocity       c = 2 * zeta * sqrt(k)
```

Two things move the shape:

- **Impact**: `snap(to: impactSquash(speed, refSpeed))` sets `amount` to `-0.45 * min(speed/refSpeed, 1)` at once and zeroes the velocity. Then the spring takes over: it overshoots to a stretch, then settles.
- **Velocity stretch**: while moving, the spring's `target` is `0.35 * min(speed/maxSpeed, 1)`. So it stretches smoothly with speed and relaxes when you slow down. Rotate the sprite so its long axis follows the velocity direction.

With the defaults `k = 400` the spring has `omega = 20 rad/s` (period 0.31 s) and `zeta = 0.35` (a couple of visible wobbles). Settling to within 1% takes about 0.5 s.

Starting guesses (ours; judge by eye):

| Parameter | Typical range | Notes |
|---|---|---|
| max stretch | 0.2 to 0.5 | above 0.5 starts to look like a cartoon smear |
| max squash on impact | 0.25 to 0.5 | scale with impact speed, small hops get small squash |
| stiffness `k` | 200 to 800 | higher is a quicker wobble (omega = sqrt(k)) |
| damping ratio | 0.25 to 0.6 | 1.0 gives no wobble at all (good for UI) |
| squash/stretch duration | 0.15 to 0.5 s | longer than that blocks the next action visually |

## Code walk-through

`Squash.swift` is about 60 lines. The spring:

```swift
mutating func step(dt: Double, target: Double = 0) {
    let sub = 1.0 / 240
    let n = max(1, Int((dt / sub).rounded(.up)))
    let h = dt / Double(n)
    let c = 2 * dampingRatio * stiffness.squareRoot()
    for _ in 0..<n {
        let a = -stiffness * (amount - target) - c * velocity
        velocity += a * h
        amount += velocity * h
        if amount < minAmount { amount = minAmount; velocity = max(velocity, 0) }
        if amount > maxAmount { amount = maxAmount; velocity = min(velocity, 0) }
    }
}
```

- Semi-implicit Euler (velocity first, then position) is stable for springs, and the fixed 1/240 substeps keep a stiff spring stable even if a frame takes 50 ms.
- The clamp also zeroes velocity into the wall, otherwise the spring sits on the limit and pushes forever.
- `scaleAlong` and `scaleAcross` are computed, not stored, so the volume rule cannot drift.
- Anchor the scale at the feet (or the contact point), not at the centre, otherwise a squashed character sinks into the floor. In the GIF the position is the bottom of the ball.

## Pitfalls

1. **Scaling about the centre.** The squash dips into the ground. Pivot at the contact point (SpriteKit: `anchorPoint = (0.5, 0)`).
2. **Non-uniform scale that changes volume.** Stretching tall without thinning looks like a bug. Always pair `along` with `1/along`.
3. **Squashing the hitbox.** The player then falls through thin platforms or hits walls differently. Keep physics separate.
4. **Same squash for every landing.** Scale with impact speed, a tiny hop should barely move.
5. **Non-uniform scale on a rotated child.** In SpriteKit and Metal the scale applies in the local axes. Put the squash on a parent node that is rotated to face the velocity and keep the art in an unrotated child.
6. **Letting the wobble block gameplay.** If the character cannot jump for 0.5 s because the animation is playing, players blame the controls. The spring is cosmetic and must never gate input.
7. **Springing the position too.** If you also use the spring for position, compounding wobble gets seasick fast. Keep one spring per property.

## How we test it

`main.swift` has 13 checks and prints `all checks PASS`: `along * across == 1` for every amount between -0.5 and 0.6; a full-speed impact squashes exactly 45%; the shape then overshoots into a stretch and settles in under 1 s; critical damping (`zeta = 1`) never overshoots; 60 Hz and 144 Hz runs agree within 0.01; stretch is 0 at rest, half at half speed and capped; the spring converges to a stretch target and the clamps hold for `snap` and for a huge kick.

```
swiftc -O Squash.swift main.swift -o squash && ./squash
python3 render.py      # rewrites media/bouncing-ball.gif (Pillow only)
```

## Try this

1. Set `dampingRatio` to 0.1, then 1.0, and watch the ball. Which suits a jelly slime, which suits a menu button?
2. Add an anticipation: before a jump, snap to -0.25 for 0.08 s, then launch. Does the jump feel more powerful?
3. Make the squash axis follow the surface normal on impact (a ball hitting a wall squashes horizontally) instead of always vertical.
