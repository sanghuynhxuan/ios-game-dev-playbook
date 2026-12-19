# Tunnelling and swept collision

![Discrete frames jump over a thin wall; the swept test finds the hit](media/tunnelling.png)

## What it is

"Tunnelling" is when a fast object moves farther in one frame than an obstacle is thick, so a collision test that only looks at the start and end positions never sees the obstacle. Swept collision tests the whole path of the frame instead and returns the time of first contact. This skill has a swept box against a box and a swept circle against a line segment.

## When to use / when not

Use it for bullets, fast dashes, falling characters at terminal speed, thin platforms and one-way ledges, and any time `speed * dt` can exceed the thinnest thing you want to hit. For slow, thick, well-spaced obstacles a plain overlap test is fine and simpler. For many moving bodies vs many moving bodies, use your physics engine's continuous collision mode instead of writing your own broad phase.

## How it works

Take a bullet at 600 units/s on a 60 Hz game: it moves `600 / 60 = 10` units per frame. A wall that is 1 unit thick is skipped entirely if the bullet is at x = 13 on one frame and x = 23 on the next.

**Rule of thumb:** you need swept tests (or substeps) whenever `speed * dt > thinnest obstacle` (strictly, more than half of it if you want a margin).

**Swept AABB** (box vs static box) uses the Minkowski trick:

1. Grow the wall by the mover's half size. Now the mover is a single point (its centre).
2. Cast a ray from the centre along this frame's movement `delta` against the grown box using the slab method: per axis compute the times the ray enters and leaves the slab; `tEnter` is the largest entry time, `tExit` the smallest exit time.
3. Hit if `tEnter <= tExit`, `tExit >= 0` and `0 <= tEnter <= 1`. `t` is the fraction of the frame completed at contact. The normal is the axis that gave the largest entry time. Example: bullet centre x = 13, half size 0.1, wall from 14: `t = (13.9 - 13) / 10 = 0.09`.

**Swept circle vs segment** is a capsule test made of four pieces: the segment pushed out by the radius on both sides (two ray-vs-segment tests) and a circle of the radius at each end point (two ray-vs-circle quadratic tests). Take the smallest `t`. The normal is the offset side's normal for a flat hit, or `(contactCentre - endpoint)` for an end cap hit.

After a hit you choose the response: stop (bullet dies), reflect, or **slide**: `v - n * dot(v, n)` when `dot < 0`, which removes only the part pointing into the surface. Move the object to `t * delta` (minus a tiny skin, like 0.001) and use the remaining time `(1 - t) * delta` for the slide.

Alternatives and their cost:

| Approach | Cost | Catches thin walls? |
|---|---|---|
| Discrete overlap after moving | 1 test | no, tunnels |
| Substeps (`speed*dt / (0.5 * thickness)` steps) | 100 tests for 600 u/s vs 0.2 wall | yes, but cost scales with speed |
| Swept test | 1 test per candidate | yes |
| Make walls thick / cap speed | free | only up to a limit (a design option for terminal velocity) |

Starting guesses (ours): skin width 0.001 to 0.01 units, cap player fall speed at about 1.5 to 2.5 times jump speed, keep a bullet's per-frame travel below 1 to 2 tile sizes if you do use substeps.

## Code walk-through

`Swept.swift` is about 120 lines with a tiny `Vec2`. The swept box:

```swift
func sweepBox(_ mover: Box, delta: Vec2, against wall: Box) -> SweepHit? {
    if mover.overlaps(wall) { return SweepHit(t: 0, normal: Vec2(0, 0)) }
    let lo = wall.min - mover.half, hi = wall.max + mover.half
    let o = mover.center
    var tEnter = -Double.infinity, tExit = Double.infinity
    var normal = Vec2(0, 0)

    func axis(_ o: Double, _ d: Double, _ lo: Double, _ hi: Double, _ n: Vec2) -> Bool {
        if d == 0 { return o > lo && o < hi }
        var t1 = (lo - o) / d, t2 = (hi - o) / d
        if t1 > t2 { swap(&t1, &t2) }
        if t1 > tEnter { tEnter = t1; normal = n * (d > 0 ? -1 : 1) }
        tExit = Swift.min(tExit, t2)
        return true
    }
    guard axis(o.x, delta.x, lo.x, hi.x, Vec2(1, 0)),
          axis(o.y, delta.y, lo.y, hi.y, Vec2(0, 1)) else { return nil }
    if tEnter > tExit || tExit < 0 || tEnter > 1 || tEnter < 0 { return nil }
    return SweepHit(t: tEnter, normal: normal)
}
```

- A zero movement on an axis cannot divide, so it is handled as "parallel": the ray must already be inside that slab, otherwise it can never hit.
- Starting inside the wall returns `t = 0` instead of silently ignoring it, so a depenetration step can take over.
- `sweepCircle` returns `t = 0` with a push-out normal when the circle already overlaps, then checks the two side offsets and two end caps and keeps the minimum `t`.
- Everything works in "fraction of this frame", independent of the actual `dt`, so the same code serves any frame rate.

## Pitfalls

1. **Fixing tunnelling by making the physics step smaller everywhere.** It costs CPU on everything for the sake of a few bullets. Sweep only the fast things.
2. **Sweeping against moving obstacles with a static test.** For two moving objects, sweep in the relative frame: subtract the obstacle's movement from the mover's.
3. **No skin width.** Stopping exactly at `t * delta` leaves the mover touching, and rounding then makes it count as overlapping next frame. Back off by a small epsilon.
4. **Treating `t = 0` as a miss.** Starting overlapped is a real case after spawns and moving platforms. Handle it explicitly.
5. **Wrong normal at corners.** The slab method picks one axis; for a corner hit that is arbitrary but consistent. If you need smooth corner sliding, use the circle/capsule test.
6. **Trusting `dt` spikes.** A frame hitch (0.2 s) makes every mover travel 12 frames at once. Clamp `dt` (for example to 1/20) before moving, or use a fixed step.
7. **Only sweeping the centre point.** A bullet is not a point. Sweep its real size (the grown-wall trick does this for you).

## How we test it

`main.swift` has 14 checks and prints `all checks PASS`. They prove: the discrete test never sees a 1-unit wall for a bullet moving 10 units per frame (so tunnelling is real); the swept test hits at exactly `t = 0.09` with normal `(-1, 0)`; moving away, a wall farther than this frame's reach, and flying parallel above the wall all report no hit; starting inside reports `t = 0`; a box falling on a floor lands at `t = 0.45` with an upward normal; `slide` keeps only the tangent; a discrete circle test jumps over a thin segment while the swept one hits the flat side at `t = 6.3/8`; a grazing end cap gives a slanted normal and a slightly wider pass misses; at the reported time the circle exactly touches the segment; 100 substeps would be needed to match one swept test.

```
swiftc -O Swept.swift main.swift -o swept && ./swept
python3 render.py      # rewrites media/tunnelling.png (Pillow only)
```

## Try this

1. Raise the bullet speed to 3000 u/s and verify the swept test still returns the right `t` while the substep count explodes.
2. Add a wall response: after the hit, move to `t * delta - 0.001 * normal`, then slide the remaining `(1 - t) * delta` along the wall. Run it into a corner and check that nothing leaks through.
3. Extend the box test to a moving wall (a lift): subtract the wall's per-frame movement from `delta` and check a bullet cannot be crushed through it.
