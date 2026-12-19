# Quaternions and gimbal lock

![slerp vs nlerp](media/slerp-vs-nlerp.png)

*CPU reference render: the same 178 degree turn interpolated with slerp (even spacing) and nlerp (uneven spacing). Script: [render.py](render.py).*

## What it is

A unit quaternion `q = (w, x, y, z)` stores a rotation as an axis `a` and an angle `theta`: `w = cos(theta/2)`, `(x,y,z) = a * sin(theta/2)`. Four floats, no trig to compose, no gimbal lock, and a clean way to blend two orientations (slerp). This folder builds a tiny `Quat` type ([Quat.swift](Quat.swift)), compares it with Euler angles, and tests the claims.

## When to use / when not

Use quaternions for: stored orientations of 3D things (camera, character bones, projectiles that spin), blending between two poses, accumulating many small rotations (gyro, physics integration).

Do not bother with them for: 2D games (one float angle is enough), data a designer edits by hand (show Euler angles in the editor, store a quaternion), or when you only rotate by a fixed set of 90 degree steps (use an integer enum).

On Apple platforms `simd_quatf` already exists and is fast. Write your own only to learn, or when you need identical results on a server. The maths below is what `simd_quatf` does.

## How it works

**Composition.** `a * b` means "do b first, then a" (Hamilton product, same order as matrices acting on column vectors). Order matters: a 90 degree turn about Z then X is not the same as X then Z (test 2 checks this with real numbers).

**Rotating a vector.** `v' = v + 2w(u x v) + 2 u x (u x v)` with `u = (x,y,z)`. About 15 multiplies, no matrix needed.

**Gimbal lock.** Euler angles stack three rotations: `R = Ry(yaw) * Rx(pitch) * Rz(roll)`. When pitch is 90 degrees, `Rx(90)` turns the roll axis (Z) into the yaw axis (Y) direction, so yaw and roll rotate about the same line. Algebra: `Rx(90) * Rz(b) = Ry(-b) * Rx(90)`, so `R = Ry(a - b) * Rx(90)`. Only `a - b` matters, one degree of freedom is gone. Test 9: `(yaw .3, roll .1)` and `(yaw .5, roll .3)` are the same rotation.

**Slerp.** For unit quaternions with angle `omega` between them (`cos(omega) = a . b`):
`slerp(a,b,t) = (sin((1-t) omega) a + sin(t omega) b) / sin(omega)`. It walks the great circle at constant speed. If `a . b < 0` negate `b` first: `q` and `-q` are the same rotation, and without the flip you take the long way round (up to 360 degrees instead of up to 180).

**nlerp** is `normalize((1-t) a + t b)`. Cheaper (no trig) and the path is the same, but the speed is not constant. Worst case at 180 degrees the middle is about 2x faster than the ends (measured in our render, see the plot).

| Situation | Pick | Why |
|---|---|---|
| Camera ease between two angles, cutscenes | slerp | even speed is visible |
| Bone blending, many per frame, small angle between poses | nlerp | difference is invisible, cheaper |
| Angle between a and b below about 2 degrees (`dot > 0.9995`) | nlerp inside slerp | `sin(omega)` is near 0, division blows up |
| Accumulating rotation each frame | multiply, then renormalize every frame (guess: every 1 to 60 frames is fine in Float32) | rounding drift makes the length differ from 1 |

## Code walk-through

The whole slerp, including the two special cases ([Quat.swift](Quat.swift)):

```swift
static func slerp(_ a: Quat, _ b: Quat, _ t: Float) -> Quat {
    var b = b
    var d = a.dot(b)
    if d < 0 { b = -b; d = -d }              // take the short way round
    if d > 0.9995 { return nlerp(a, b, t) }   // nearly parallel: sin(theta) is tiny
    let theta = acosf(d)
    let s = sinf(theta)
    let wa = sinf((1 - t) * theta) / s
    let wb = sinf(t * theta) / s
    return Quat(w: wa * a.w + wb * b.w, x: wa * a.x + wb * b.x,
                y: wa * a.y + wb * b.y, z: wa * a.z + wb * b.z)
}
```

And the Euler extraction, which shows exactly where lock hurts: when `|sin(pitch)|` is about 1 we cannot recover yaw and roll separately, so we pick roll = 0 and fold everything into yaw:

```swift
if abs(sp) > 0.99999 {
    let sum = sp > 0 ? atan2f(r01, r00) : atan2f(-r01, r00)   // yaw - roll, or yaw + roll
    return (sum, asinf(sp), 0)
}
```

## Pitfalls

1. **Forgetting the `dot < 0` flip.** A character spins 340 degrees the wrong way once in a while. Always negate or use `abs(dot)` for angle checks.
2. **Comparing with `acos(dot)` near 1.** `acosf(1 - 6e-8)` is about 3.5e-4, not 0. Compare rotations with `1 - abs(dot) < 1e-6` (see `same()` in [main.swift](main.swift)).
3. **Multiplying in the wrong order.** `delta * current` rotates about the world axes, `current * delta` rotates about the object's own axes. Pick one and name it.
4. **Never renormalizing.** After thousands of multiplies the length drifts and the object slowly shears (matrix path) or scales.
5. **Interpolating Euler angles.** Blending yaw/pitch/roll separately does not follow a great circle and can pass through the lock. Convert to quaternions, slerp, convert back only for display.
6. **Using `-q` and `q` as different keys.** Hashing or comparing quaternions for equality needs the double cover in mind: test `|dot|`, not component equality.
7. **Assuming Euler order is universal.** Yaw-pitch-roll about Y-X-Z here; other engines use Z-Y-X. Say the order in your code comments.

## How we test it

[main.swift](main.swift) has 15 checks, run with:

```sh
swiftc -O Quat.swift main.swift -o quat && ./quat
```

They cover composition order, matrix agreement, inverse, slerp endpoints and constant speed, nlerp non-constant speed, the shortest-path flip, unit length, the exact gimbal collapse (two different Euler triples give one rotation), that quaternion steps stay independent at the lock pose, and an Euler round trip. Expected last line: `all checks PASS`.

Render (needs `numpy` and `Pillow`): `python3 -B render.py` writes `media/slerp-vs-nlerp.png`.

## Try this

1. Change `qb` in the checks to 179.9 degrees and watch the nlerp speed ratio grow. At what angle does `dot > 0.9995` switch slerp to nlerp (hint: `2 * acos(0.9995)`, about 3.6 degrees in quaternion space)?
2. Add a function that rotates toward a target at a fixed 90 degrees per second (`t = min(1, speed * dt / angle)`), and test that it arrives in the expected time.
3. Sweep pitch from 80 to 90 degrees in 0.1 degree steps, extract Euler angles each time, and plot yaw and roll. Watch them swing wildly near 90 while the quaternion changes smoothly.

Related: [visual and lighting notes](../../../docs/04-visuals-lighting-effects.md).
