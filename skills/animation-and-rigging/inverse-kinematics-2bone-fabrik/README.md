# Inverse Kinematics: Analytic 2-Bone IK and FABRIK

![Analytic 2-Bone IK and 5-Bone FABRIK Convergence](media/ik-solvers.png)

## What it is

Two complementary, dependency-free Swift (`simd`) inverse kinematics solvers for game characters and articulated props:
1. **Analytic 2-Bone IK (`TwoBoneIK`)** using the law of cosines plus a pole-vector bend plane for legs (hip/knee/ankle) and arms (shoulder/elbow/wrist), with clean reach clamping (`[|L1 - L2| + eps, 0.999 * (L1 + L2)]`) to avoid straight-limb snaps and `NaN`.
2. **Multi-Joint FABRIK (`FABRIKSolver`)** (Forward And Backward Reaching Inverse Kinematics) for chains of 3+ bones (spines, tentacles, mechanical arms, dragon necks) with exact segment-length preservation, base-pin restoration, and configurable tolerance and iteration cap.

## When to use / when not

**Use it when:**
- Planting character feet onto uneven slopes, stairs, or ledges (`TwoBoneIK`), or locking hands onto weapon grips, steering wheels, and climb holds.
- Solving long articulated chains (`FABRIKSolver`) where an iterative geometric solver gives smooth, natural poses in under a microsecond per chain.
- You want deterministic, exact-length solves with zero Jacobian matrix inversions or singular-value decompositions.

**Do not use it when:**
- You need strict per-axis anatomical joint limits (hinge/cone/twist constraints) across a 6-DOF industrial robot arm; basic FABRIK needs an extra cone-clamping projection pass after each joint step.
- Multiple end-effectors share a coupled torso or pelvis simultaneously (full-body IK); pair these limb solvers with a pelvis height offset or a full-body cyclic/QP solver.

## How it works

### 1. Analytic 2-bone IK with pole-vector plane

Given root `R`, target `T`, bone lengths `L1, L2`, and pole target `P`:
1. Clamp target distance `d = |T - R|` to `[|L1 - L2| + 1e-4, maxReachRatio * (L1 + L2)]` (default `maxReachRatio = 0.999`). Clamping slightly below `L1 + L2` eliminates the harsh knee-pop discontinuity when a foot reaches full extension.
2. Construct an orthonormal bend plane from the target ray `dir = normalize(T - R)` and the perpendicular component of the pole vector `bendDir = normalize((P - R) - dir * dot(P - R, dir))`. If `P - R` is colinear with `dir`, fall back deterministically to a perpendicular axis.
3. Solve the root-joint angle via the law of cosines:
   `cosAlpha = clamp((L1^2 + d^2 - L2^2) / (2 * L1 * d), -1, 1)`
   `sinAlpha = sqrt(max(0, 1 - cosAlpha^2))`
4. Place the joints directly:
   `mid = R + dir * (L1 * cosAlpha) + bendDir * (L1 * sinAlpha)`
   `end = R + dir * d`

By the law of cosines identity, `|mid - R| == L1` and `|end - mid| == L2` analytically (`maxErr = 5.96e-08 m` measured across varied 3D targets) while `mid` bends strictly into the pole hemisphere (`minDot = 1.000000`).

### 2. Multi-joint FABRIK (Forward And Backward Reaching)

FABRIK operates directly on joint positions `p[0..n-1]` without angles or Jacobians:
1. If `|target - origin| >= sum(lengths)`, stretch every joint collinearly along the ray from `origin` to `target` in 1 pass.
2. Otherwise repeat up to `maxIterations` while `|p[n-1] - target| > tolerance`:
   - **Forward pass (tip -> root):** Snap `p[n-1] = target` and pull each parent `p[i]` onto the sphere of radius `lengths[i]` around `p[i+1]`.
   - **Backward pass (root -> tip):** Restore the pinned root `p[0] = origin` and push each child `p[i+1]` onto the sphere of radius `lengths[i]` around `p[i]`.

Because the backward pass runs last, root drift is `0.00e+00` and every segment length stays exact (`0.00e+00` error measured). On a 5-joint (4-segment) 3D chain, FABRIK converges below `1e-3 m` in `4` iterations (`err = 3.17e-04 m`).

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| 2-bone `maxReachRatio` | `0.999` | GUESS | Avoids straight-knee singularity and visual pop |
| 2-bone `minReach` margin | `|L1 - L2| + 1e-4` | GUESS | Prevents `acos` domain error on folded limbs |
| FABRIK default `tolerance` / `maxIterations` | `1e-3 m` / `20` | GUESS | Sub-millimeter accuracy with bounded frame budget |
| 2-bone reachable end-effector error | `2.98e-08 m` | MEASURED | 3D target with asymmetric `L1 = 0.60`, `L2 = 0.50` |
| 2-bone bone length preservation (`L1, L2`) | `5.96e-08 m` | MEASURED | Max error across 4 targets, far clamp, and inner clamp |
| 2-bone pole hemisphere alignment (`minDot`) | `1.000000` | MEASURED | Tested across `+Z`, `-Z`, and `+X` pole vectors |
| FABRIK 5-joint convergence | `4 iters` (`err = 3.17e-04 m`) | MEASURED | Reaches 3D target monotonically (`<= 10` iter cap) |
| FABRIK segment length / root drift error | `0.00e+00 m` / `0.00e+00 m` | MEASURED | Exact post-backward-pass constraint satisfaction |
| Throughput (`50k` solves each) | `0.041 us` (2-bone), `0.531 us` (FABRIK) | MEASURED | Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The pole-plane law-of-cosines solver (`TwoBoneIK.solve`) and one FABRIK forward/backward iteration in `InverseKinematics.swift`:

```swift
// 2-bone analytic solve (clamped distance + pole plane + law of cosines)
let clampedDist = min(max(rawDist, minReach), maxReach)
let dir = rawDist > 1e-6 ? (toTarget / rawDist) : safeNormalize(poleOffset, fallback: fallbackDir)
let polePerp = poleOffset - dir * simd_dot(poleOffset, dir)
let bendDir = simd_length(polePerp) > 1e-5 ? simd_normalize(polePerp) : orthogonalFallback(to: dir)

let cosAlpha = min(max((l1 * l1 + clampedDist * clampedDist - l2 * l2) / (2.0 * l1 * clampedDist), -1.0), 1.0)
let sinAlpha = sqrt(max(0.0, 1.0 - cosAlpha * cosAlpha))
let mid = root + dir * (l1 * cosAlpha) + bendDir * (l1 * sinAlpha)
let end = root + dir * clampedDist

// FABRIK forward + backward iteration
p[n - 1] = target
for i in stride(from: n - 2, through: 0, by: -1) {
    let dir = safeUnitDir(p[i] - p[i + 1], fallback: SIMD3<Float>(-1, 0, 0))
    p[i] = p[i + 1] + dir * lengths[i]
}
p[0] = origin
for i in 0..<(n - 1) {
    let dir = safeUnitDir(p[i + 1] - p[i], fallback: SIMD3<Float>(1, 0, 0))
    p[i + 1] = p[i] + dir * lengths[i]
}
```

## Pitfalls

- **Letting `cosAlpha` drift to `1.0000001` or `-1.0000001`:** Floating-point rounding at full extension (`d == L1 + L2`) or full fold (`d == |L1 - L2|`) makes `1 - cosAlpha^2` slightly negative, turning `sqrt` or `acos` into `NaN` and exploding the entire skeleton. Always clamp both `clampedDist` and `cosAlpha`.
- **Colinear pole vector causing sideways knee flips:** When the pole target lies directly on the line from hip to foot, `polePerp` becomes zero length. Guard with a length threshold (`1e-5`) and deterministic orthogonal fallback instead of dividing by zero.
- **Unreachable targets spinning FABRIK for `maxIterations`:** If `|target - origin| >= totalLength`, running forward/backward passes wastes iterations oscillating slightly before straightening. Detect unreachable targets upfront and project the chain onto the target ray in one pass.
- **Forgetting to lower the pelvis for foot IK on slopes:** If one foot stands on a step `0.35 m` higher than the other and the hip stays at flat-ground height, the lower leg hits the `0.999` over-reach clamp and floats off the ground. Lower the pelvis by the lowest foot's ground delta before running 2-bone IK on both legs.
- **Using FABRIK without an initial pose bias:** FABRIK inherits the curvature of `initialJoints`. Feeding a straight collinear chain aligned directly with `target` creates a singular line where no bend direction exists until perturbed; feed the current animated pose (or a slight pre-bend) each frame.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 InverseKinematics.swift main.swift -o /tmp/t_ik && /tmp/t_ik && rm -f /tmp/t_ik
```

Regenerate the 2-panel visualization from the compiled Swift `--dump` output:

```bash
python3 -B render.py
```

The test harness runs 12 `check(...)` assertions verifying: 2-bone reachable target accuracy (`< 1e-4`), exact `L1`/`L2` preservation (`< 1e-5`), strict pole-hemisphere knee bending across 3 orthogonal poles, clean `0.999 * (L1 + L2)` far-target stretch with zero `NaN`, safe inner-radius and zero-distance clamping, colinear pole fallback, FABRIK 5-joint convergence within `1e-3` in `<= 10` iterations, exact segment-length preservation (`< 1e-4`), zero root drift, unreachable straight-ray stretch, monotonic per-iteration error decay plus 50k-solve throughput, and bit-identical determinism.

## Try this

1. **Flip the knee backward (digitigrade / bird leg):** Negate `poleOffset.x` from `+0.65` to `-0.65` in `dumpVisualData()`, re-run `python3 -B render.py`, and observe the knee bending cleanly toward `-X` without touching any other math.
2. **Test soft-knee dampening near full reach:** Lower `maxReachRatio` from `0.999` to `0.97` in `TwoBoneIK.solve` for the `Over-reach` case and compare the remaining knee angle (`interiorAngleRad`) to see how animation rigs hide hyperextension pops.
3. **Add a soft pole attraction to FABRIK:** After the backward pass in `FABRIKSolver.solve`, nudge interior joints `p[1..n-2]` slightly toward a bend guide point and re-run one backward length pass, then check how many extra iterations are needed to stay under `1e-3 m`.
