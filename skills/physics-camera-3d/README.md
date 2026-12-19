# Physics and 3D camera

Eight small, dependency-free Swift samples (`Foundation` and `simd` only) covering 2D rigid-body impulses, springs and constraints, 3D capsule character movement, spring-arm orbit cameras, screen-to-world picking, projectile ballistics, arcade vehicle drift physics and Verlet ragdolls. Each folder contains a README guide, deterministic Swift code, a `main.swift` test suite printing `all checks PASS` (exiting 1 on failure), and a `render.py` script that builds its committed image in `media/` from live simulation output.

Run any sample from its folder:
```sh
swiftc -O -swift-version 5 *.swift -o /tmp/skill && /tmp/skill
```

| Skill | One line | Run |
|---|---|---|
| [rigid-body-2d-impulses](rigid-body-2d-impulses/) | 2D circle/AABB impulses, restitution threshold, Coulomb friction and slop-stabilized stacking | `swiftc -O -swift-version 5 *.swift -o /tmp/s && /tmp/s` |
| [joints-and-springs](joints-and-springs/) | Damped Hooke springs, XPBD distance chains, angle limits and sub-stepped high-stiffness stability | same, plus `render.py` |
| [character-controller-3d](character-controller-3d/) | 3D capsule collide-and-slide, slope limit, stair auto-step with headroom and crest ground snap | same, plus `render.py` |
| [camera-3d-follow-orbit](camera-3d-follow-orbit/) | Spherical orbit camera, instant spring-arm pull-in, half-life pop-out and look-ahead | same, plus `render.py` |
| [raycast-and-picking](raycast-and-picking/) | Screen-to-world unproject (Metal `[0, 1]` NDC), sphere/AABB/plane and Moller-Trumbore triangle pick | same, plus `render.py` |
| [projectile-ballistics](projectile-ballistics/) | Low/high ballistic arc solver, moving-target lead intercept and quadratic air-drag comparison | same, plus `render.py` |
| [vehicle-arcade-physics](vehicle-arcade-physics/) | Arcade kart acceleration, speed-scaled steering, drift slip, boost meter and traction assist | same, plus `render.py` |
| [ragdoll-lite](ragdoll-lite/) | Verlet stick-figure ragdoll, iterative distance/bend constraints and floor friction settling | same, plus `render.py` |

Benchmarks in the READMEs were measured with `swiftc -O` on an Apple Silicon laptop class machine. Starting parameters marked GUESS should be tuned in playtests.
